#include "control.h"

#include <QtCore/QCoreApplication>
#include <QtCore/QDir>
#include <QtCore/QFileInfo>
#include <QtCore/QHash>
#include <QtCore/QJsonArray>
#include <QtCore/QJsonDocument>
#include <QtCore/QJsonObject>
#include <QtCore/QMetaEnum>
#include <QtCore/QMetaProperty>
#include <QtCore/QMimeData>
#include <QtCore/QMutex>
#include <QtCore/QPointer>
#include <QtCore/QRegularExpression>
#include <QtCore/QTimer>
#include <QtCore/QUrl>
#include <QtGui/QAccessible>
#include <QtGui/QDesktopServices>
#include <QtGui/QDragEnterEvent>
#include <QtGui/QDragLeaveEvent>
#include <QtGui/QDragMoveEvent>
#include <QtGui/QDropEvent>
#include <QtGui/QGuiApplication>
#include <QtGui/QImage>
#include <QtGui/QKeySequence>
#include <QtGui/QTextDocumentFragment>
#include <QtNetwork/QLocalServer>
#include <QtNetwork/QLocalSocket>
#include <QtQml/QQmlApplicationEngine>
#include <QtQuick/QQuickItem>
#include <QtQuick/QQuickWindow>
#include <atomic>

#include "glue.h"

// What QTest itself sends input with (declared in qtestmouse.h and qtestkeyboard.h, exported by QtGui): unlike
// QCoreApplication::sendEvent it also runs shortcuts and keeps the application's button state right.
Q_GUI_EXPORT void qt_handleMouseEvent(QWindow *window, const QPointF &local, const QPointF &global,
                                      Qt::MouseButtons state, Qt::MouseButton button, QEvent::Type type,
                                      Qt::KeyboardModifiers mods, int timestamp);
Q_GUI_EXPORT void qt_handleKeyEvent(QWindow *window, QEvent::Type type, int key, Qt::KeyboardModifiers mods,
                                    const QString &text = QString(), bool autorep = false, ushort count = 1);

namespace skradle {
namespace {

std::atomic<bool> g_control{false};
bool g_sample = false;

struct Failure {
    QString text;
};
[[noreturn]] void fail(const QString &text) { throw Failure{text}; }

// ---- events ----

struct Note {
    QString kind;
    QString text;
};
QMutex g_notes_lock;
QList<Note> g_notes;

// Each note is handed out once.
QJsonArray take_notes() {
    const QMutexLocker lock(&g_notes_lock);
    QJsonArray out;
    for (const Note &note : std::as_const(g_notes)) out.append(QJsonObject{{"kind", note.kind}, {"text", note.text}});
    g_notes.clear();
    return out;
}

// ---- element numbers: an element keeps its number for as long as it lives ----

QHash<const QObject *, int> g_numbers;
QHash<int, QPointer<QQuickItem>> g_items;
int g_next_number = 1;

int number_of(QQuickItem *item) {
    const auto known = g_numbers.constFind(item);
    // The address may belong to an earlier, destroyed item.
    if (known != g_numbers.constEnd() && g_items.value(*known) == item) return *known;
    const int number = g_next_number++;
    g_numbers.insert(item, number);
    g_items.insert(number, item);
    return number;
}

QQuickItem *item_of(const QJsonObject &request) {
    const int number = request.value("ref").toInt();
    QQuickItem *item = g_items.value(number);
    if (!item) fail(QStringLiteral("element %1 is gone; take a new snapshot").arg(number));
    return item;
}

QQuickWindow *window() {
    QQmlApplicationEngine *engine = current_engine();
    auto *found = engine ? qobject_cast<QQuickWindow *>(engine->rootObjects().value(0)) : nullptr;
    if (!found) fail(QStringLiteral("the app has no window"));
    return found;
}

// ---- the tree ----

struct PopupEntry {
    QQuickItem *item;
    bool modal;
};

// Open popups (dialogs, menus, tooltips), lowest first.
QList<PopupEntry> open_popups(QQuickWindow *win) {
    QList<PopupEntry> out;
    for (QQuickItem *layer : win->contentItem()->childItems()) {
        if (!layer->inherits("QQuickOverlay")) continue;
        for (QQuickItem *item : layer->childItems())
            if (item->isVisible() && item->inherits("QQuickPopupItem"))
                out.append({item, item->parent() && item->parent()->property("modal").toBool()});
    }
    std::stable_sort(out.begin(), out.end(),
                     [](const PopupEntry &a, const PopupEntry &b) { return a.item->z() < b.item->z(); });
    return out;
}

QString shown_text(const QQuickItem *text) {
    const QString raw = text->property("text").toString();
    const bool rich = text->property("textFormat").toInt() == Qt::RichText;
    return (rich ? QTextDocumentFragment::fromHtml(raw).toPlainText() : raw).simplified();
}

void walk(QQuickItem *item, QRectF clip, double opacity, const QString &owner, QJsonArray &out) {
    opacity *= item->opacity();
    if (!item->isVisible() || opacity < 0.02 || item->inherits("QQuickOverlay")) return;
    const QRectF box = item->mapRectToScene(QRectF(0, 0, item->width(), item->height()));
    if (item->clip()) clip = clip.intersected(box);

    QJsonArray *target = &out;
    QJsonObject node;
    QJsonArray children;
    QString inside = owner;
    QAccessibleInterface *face = QAccessible::queryAccessibleInterface(item);
    if (!face && item->inherits("QQuickText")) {
        // Text without a role is on screen all the same.
        const QString text = shown_text(item);
        // Not what the element around it already says, nor a tile's initial.
        if (text.size() > 1 && !owner.contains(text)) {
            node = {{"ref", number_of(item)}, {"role", "StaticText"}, {"name", text}};
            if (clip.intersected(box).isEmpty()) node["states"] = QJsonArray{"out-of-view"};
            out.append(node);
        }
        return;
    }
    if (face && face->isValid()) {
        const QAccessible::Role role = face->role();
        const QAccessible::State state = face->state();
        QString name = face->text(QAccessible::Name).simplified();
        const bool unnamed = name.isEmpty();
        if (unnamed && item->inherits("QQuickText")) name = shown_text(item);
        const bool group = role == QAccessible::Client || role == QAccessible::NoRole ||
                           role == QAccessible::Grouping || role == QAccessible::Pane || role == QAccessible::Dialog ||
                           role == QAccessible::PopupMenu || role == QAccessible::List;
        // What the element around it already says.
        const bool label = role == QAccessible::StaticText && (name.isEmpty() || owner.contains(name));
        const bool bar = role == QAccessible::ScrollBar || role == QAccessible::Separator;
        if (!label && !bar && !(group && name.isEmpty())) {
            node["ref"] = number_of(item);
            node["role"] = QString::fromLatin1(QMetaEnum::fromType<QAccessible::Role>().valueToKey(role));
            node["name"] = name;
            const QString about = face->text(QAccessible::Description).simplified();
            if (!about.isEmpty() && about != name) node["about"] = about;
            if (state.passwordEdit) {
                node["value"] = QStringLiteral("(hidden)");
            } else {
                QString value = face->text(QAccessible::Value);
                if (value.isEmpty() && face->valueInterface())
                    value = face->valueInterface()->currentValue().toString();
                if (value.isEmpty() && role == QAccessible::ComboBox) value = item->property("displayText").toString();
                if (!value.isEmpty() && value != name) node["value"] = value;
            }
            QJsonArray states;
            if (!item->isEnabled() || state.disabled) states.append("disabled");
            if (state.checkable || role == QAccessible::CheckBox || role == QAccessible::RadioButton)
                states.append(state.checked ? "on" : "off");
            if (state.selected) states.append("selected");
            if (state.expanded) states.append("open");
            // A screen reader says nothing here: a mistake in the QML.
            if (unnamed) states.append("unnamed");
            if (item->hasActiveFocus()) states.append("focused");
            if (clip.intersected(box).isEmpty() && !box.isEmpty()) states.append("out-of-view");
            if (!states.isEmpty()) node["states"] = states;
            target = &children;
            inside = QStringList{owner, name, about, node.value("value").toString()}.join(QLatin1Char('\n'));
        }
    }
    for (QQuickItem *child : item->childItems()) walk(child, clip, opacity, inside, *target);
    if (target == &children) {
        if (!children.isEmpty()) node["children"] = children;
        out.append(node);
    }
}

// The open file or folder dialog. It is a window of its own, so it is looked for among the items' QML children.
QObject *open_file_dialog(QQuickItem *item) {
    for (QObject *child : item->children())
        if (child->inherits("QQuickAbstractDialog") && child->property("visible").toBool()) return child;
    for (QQuickItem *child : item->childItems())
        if (QObject *found = open_file_dialog(child)) return found;
    return nullptr;
}

QJsonObject tree() {
    QQuickWindow *win = window();
    const QRectF all(0, 0, win->width(), win->height());
    QJsonArray page;
    walk(win->contentItem(), all, 1, QString(), page);
    QJsonArray popups;
    for (const PopupEntry &popup : open_popups(win)) {
        QJsonArray content;
        walk(popup.item, all, 1, QString(), content);
        popups.append(QJsonObject{{"modal", popup.modal}, {"tree", content}});
    }
    if (const QObject *dialog = open_file_dialog(win->contentItem())) {
        const QJsonObject node{{"ref", 0},
                               {"role", "Dialog"},
                               {"name", dialog->property("title").toString()},
                               {"about", "a file dialog: answer with choose"}};
        popups.append(QJsonObject{{"modal", true}, {"tree", QJsonArray{node}}});
    }
    return {{"width", win->width()}, {"height", win->height()}, {"tree", page}, {"popups", popups}};
}

// ---- input ----

// Scrolls every flickable around `item` so that its middle can be seen.
void reveal(QQuickItem *item) {
    for (QQuickItem *outer = item->parentItem(); outer; outer = outer->parentItem()) {
        if (!outer->inherits("QQuickFlickable")) continue;
        const QRectF box = item->mapRectToItem(outer, QRectF(0, 0, item->width(), item->height()));
        const auto shift = [&](const char *position, const char *content, qreal from, qreal size, qreal view) {
            const qreal margin = 8;
            qreal by = 0;
            if (size + 2 * margin > view)
                by = from + size / 2 - view / 2;
            else if (from < margin)
                by = from - margin;
            else if (from + size > view - margin)
                by = from + size - view + margin;
            const qreal now = outer->property(position).toReal();
            const qreal most = qMax<qreal>(0, outer->property(content).toReal() - view);
            const qreal next = qBound<qreal>(0, now + by, most);
            if (next != now) outer->setProperty(position, next);
        };
        shift("contentY", "contentHeight", box.y(), box.height(), outer->height());
        shift("contentX", "contentWidth", box.x(), box.width(), outer->width());
    }
}

QString describe(QQuickItem *item) {
    for (QQuickItem *i = item; i; i = i->parentItem()) {
        QAccessibleInterface *face = QAccessible::queryAccessibleInterface(i);
        const QString name = face ? face->text(QAccessible::Name).simplified() : QString();
        if (!name.isEmpty()) return QStringLiteral("\"%1\"").arg(name);
    }
    return QString::fromLatin1(item->metaObject()->className());
}

// The topmost item at `scene` that takes mouse presses, in painting order.
QQuickItem *taker_at(QQuickItem *item, const QPointF &scene) {
    if (!item->isVisible() || !item->isEnabled() || item->opacity() < 0.02 || item->inherits("QQuickOverlay"))
        return nullptr;
    const bool within = item->contains(item->mapFromScene(scene));
    if (item->clip() && !within) return nullptr;
    QList<QQuickItem *> children = item->childItems();
    std::stable_sort(children.begin(), children.end(), [](QQuickItem *a, QQuickItem *b) { return a->z() < b->z(); });
    for (auto child = children.crbegin(); child != children.crend(); ++child)
        if ((*child)->z() >= 0)
            if (QQuickItem *hit = taker_at(*child, scene)) return hit;
    if (within && item->acceptedMouseButtons() != Qt::NoButton) return item;
    for (auto child = children.crbegin(); child != children.crend(); ++child)
        if ((*child)->z() < 0)
            if (QQuickItem *hit = taker_at(*child, scene)) return hit;
    return nullptr;
}

bool related(QQuickItem *a, QQuickItem *b) { return a == b || a->isAncestorOf(b) || b->isAncestorOf(a); }

// Where a real pointer would press `item`; fails with the reason when a player could not.
QPointF aim(QQuickItem *item) {
    if (!item->isVisible()) fail(QStringLiteral("%1 is not visible").arg(describe(item)));
    if (!item->isEnabled()) fail(QStringLiteral("%1 is disabled").arg(describe(item)));
    QQuickWindow *win = window();
    if (open_file_dialog(win->contentItem())) fail(QStringLiteral("a file dialog is open (choose)"));
    reveal(item);
    const QPointF at = item->mapToScene(QPointF(item->width() / 2, item->height() / 2));
    if (!QRectF(0, 0, win->width(), win->height()).contains(at))
        fail(QStringLiteral("%1 is outside the window").arg(describe(item)));
    const QList<PopupEntry> popups = open_popups(win);
    for (auto popup = popups.crbegin(); popup != popups.crend(); ++popup) {
        if (popup->item == item || popup->item->isAncestorOf(item)) return at;
        // A tooltip lets the pointer through.
        if (popup->item->parent() && popup->item->parent()->inherits("QQuickToolTip")) continue;
        if (popup->modal || popup->item->contains(popup->item->mapFromScene(at)))
            fail(QStringLiteral("%1 is behind %2").arg(describe(item), describe(popup->item)));
    }
    QQuickItem *hit = taker_at(win->contentItem(), at);
    if (hit && !related(hit, item)) fail(QStringLiteral("%1 is covered by %2").arg(describe(item), describe(hit)));
    return at;
}

Qt::KeyboardModifiers modifiers_of(const QJsonObject &request) {
    Qt::KeyboardModifiers out;
    for (const QJsonValue &v : request.value("modifiers").toArray()) {
        const QString m = v.toString().toLower();
        if (m == QLatin1String("shift"))
            out |= Qt::ShiftModifier;
        else if (m == QLatin1String("ctrl") || m == QLatin1String("cmd"))
            out |= Qt::ControlModifier;  // Qt's Control is the Command key on macOS.
        else if (m == QLatin1String("alt"))
            out |= Qt::AltModifier;
        else
            fail(QStringLiteral("unknown modifier %1").arg(m));
    }
    return out;
}

void point(const QPointF &at, QEvent::Type type, Qt::MouseButton button, Qt::KeyboardModifiers mods) {
    static int clock = 1000;
    QQuickWindow *win = window();
    const Qt::MouseButtons held = type == QEvent::MouseButtonPress ? button : Qt::NoButton;
    qt_handleMouseEvent(win, at, win->mapToGlobal(at), held, button, type, mods, ++clock);
    // Two separate clicks must not count as a double click.
    if (type == QEvent::MouseButtonRelease) clock += 1000;
}

void click(const QJsonObject &request) {
    const QPointer<QQuickItem> item = item_of(request);
    const Qt::KeyboardModifiers mods = modifiers_of(request);
    const Qt::MouseButton button =
        request.value("button").toString() == QLatin1String("right") ? Qt::RightButton : Qt::LeftButton;
    const QPointF at = aim(item);
    point(at, QEvent::MouseMove, Qt::NoButton, mods);
    if (request.value("hover").toBool()) return;
    point(at, QEvent::MouseButtonPress, button, mods);
    point(at, QEvent::MouseButtonRelease, button, mods);
}

void press(const QJsonObject &request) {
    QQuickItem *item = item_of(request);
    if (!item->isEnabled()) fail(QStringLiteral("%1 is disabled").arg(describe(item)));
    QAccessibleInterface *face = QAccessible::queryAccessibleInterface(item);
    QAccessibleActionInterface *actions = face ? face->actionInterface() : nullptr;
    const QStringList names = actions ? actions->actionNames() : QStringList();
    for (const QString &wanted :
         {QAccessibleActionInterface::pressAction(), QAccessibleActionInterface::toggleAction()})
        if (names.contains(wanted)) return actions->doAction(wanted);
    fail(QStringLiteral("%1 has no press action for screen readers").arg(describe(item)));
}

void send_key(int key, Qt::KeyboardModifiers mods, const QString &text) {
    qt_handleKeyEvent(window(), QEvent::KeyPress, key, mods, text);
    qt_handleKeyEvent(window(), QEvent::KeyRelease, key, mods, text);
}

void key(const QJsonObject &request) {
    static const QHash<QString, QString> aliases{{"escape", "Esc"},         {"enter", "Return"}, {"pagedown", "PgDown"},
                                                 {"pageup", "PgUp"},        {"delete", "Del"},   {"cmd", "Ctrl"},
                                                 {"backspace", "Backspace"}};
    QStringList parts = request.value("key").toString().split(QLatin1Char('+'), Qt::SkipEmptyParts);
    for (QString &part : parts) part = aliases.value(part.trimmed().toLower(), part.trimmed());
    const QKeySequence sequence = QKeySequence::fromString(parts.join(QLatin1Char('+')), QKeySequence::PortableText);
    if (sequence.count() != 1 || sequence[0].key() == Qt::Key_unknown)
        fail(QStringLiteral("unknown key %1").arg(request.value("key").toString()));
    const int code = sequence[0].key();
    const Qt::KeyboardModifiers mods = sequence[0].keyboardModifiers();
    QString text;
    if (!(mods & ~Qt::KeyboardModifiers(Qt::ShiftModifier))) {
        if (code == Qt::Key_Return)
            text = QStringLiteral("\r");
        else if (code >= 0x20 && code < 0x7f)
            text = mods & Qt::ShiftModifier ? QString(QChar(code)) : QString(QChar(code)).toLower();
    }
    send_key(code, mods, text);
}

void type_text(const QJsonObject &request) {
    if (request.contains("ref")) {
        QQuickItem *item = item_of(request);
        click(QJsonObject{{"ref", request.value("ref")}});
        if (!item->hasActiveFocus()) item->forceActiveFocus(Qt::MouseFocusReason);
    }
    QQuickItem *focus = window()->activeFocusItem();
    if (!focus || !focus->flags().testFlag(QQuickItem::ItemAcceptsInputMethod))
        fail(QStringLiteral("no text field has the focus"));
    if (request.value("replace").toBool()) {
        send_key(Qt::Key_A, Qt::ControlModifier, QString());
        send_key(Qt::Key_Backspace, Qt::NoModifier, QString());
    }
    for (const QChar c : request.value("text").toString()) {
        if (c == QLatin1Char('\n'))
            send_key(Qt::Key_Return, Qt::NoModifier, QStringLiteral("\r"));
        else
            send_key(c.unicode() < 0x7f ? c.toUpper().unicode() : 0, Qt::NoModifier, QString(c));
    }
}

QQuickItem *largest_flickable(QQuickItem *item) {
    if (!item->isVisible() || item->opacity() < 0.02) return nullptr;
    QQuickItem *best = nullptr;
    const auto area = [](const QQuickItem *i) { return i ? i->width() * i->height() : 0; };
    if (item->inherits("QQuickFlickable") && item->property("contentHeight").toReal() > item->height() + 1) best = item;
    for (QQuickItem *child : item->childItems()) {
        QQuickItem *found = largest_flickable(child);
        if (area(found) > area(best)) best = found;
    }
    return best;
}

QJsonObject scroll(const QJsonObject &request) {
    QQuickWindow *win = window();
    if (request.contains("ref") && !request.contains("to")) {
        reveal(item_of(request));
        return {};
    }
    QQuickItem *view = nullptr;
    if (request.contains("ref")) {
        for (QQuickItem *i = item_of(request); i && !view; i = i->parentItem())
            if (i->inherits("QQuickFlickable")) view = i;
    } else {
        const QList<PopupEntry> popups = open_popups(win);
        if (!popups.isEmpty()) view = largest_flickable(popups.last().item);
        if (!view) view = largest_flickable(win->contentItem());
    }
    if (!view) fail(QStringLiteral("nothing here scrolls"));
    const qreal most = qMax<qreal>(0, view->property("contentHeight").toReal() - view->height());
    const qreal now = view->property("contentY").toReal();
    const QString to = request.value("to").toString();
    qreal next = now;
    if (to == QLatin1String("top"))
        next = 0;
    else if (to == QLatin1String("bottom"))
        next = most;
    else if (to == QLatin1String("up"))
        next = now - view->height() * 0.8;
    else if (to == QLatin1String("down"))
        next = now + view->height() * 0.8;
    else
        fail(QStringLiteral("scroll to top, bottom, up, down or an element"));
    next = qBound<qreal>(0, next, most);
    view->setProperty("contentY", next);
    return {{"position", qRound(next)}, {"end", qRound(most)}};
}

QList<QUrl> urls_of(const QJsonObject &request) {
    QList<QUrl> urls;
    for (const QJsonValue &v : request.value("files").toArray()) {
        const QFileInfo file(v.toString());
        if (!file.exists()) fail(QStringLiteral("no such file: %1").arg(v.toString()));
        urls.append(QUrl::fromLocalFile(file.absoluteFilePath()));
    }
    if (urls.isEmpty()) fail(QStringLiteral("name at least one file"));
    return urls;
}

void drop(const QJsonObject &request) {
    QQuickWindow *win = window();
    QMimeData data;
    data.setUrls(urls_of(request));
    const QPointF at = request.contains("ref") ? aim(item_of(request)) : QPointF(win->width() / 2, win->height() / 2);
    for (const PopupEntry &popup : open_popups(win))
        if (popup.modal) fail(QStringLiteral("%1 is open").arg(describe(popup.item)));
    QDragEnterEvent enter(at.toPoint(), Qt::CopyAction, &data, Qt::LeftButton, Qt::NoModifier);
    QCoreApplication::sendEvent(win, &enter);
    QDragMoveEvent move(at.toPoint(), Qt::CopyAction, &data, Qt::LeftButton, Qt::NoModifier);
    QCoreApplication::sendEvent(win, &move);
    if (!move.isAccepted()) {
        QDragLeaveEvent leave;
        QCoreApplication::sendEvent(win, &leave);
        fail(QStringLiteral("nothing here accepts dropped files"));
    }
    QDropEvent dropped(at, Qt::CopyAction, &data, Qt::LeftButton, Qt::NoModifier);
    QCoreApplication::sendEvent(win, &dropped);
}

// The Qt Quick popup behind a file dialog (null when the system's own panel is used).
QObject *file_dialog_popup() {
    for (QWindow *candidate : QGuiApplication::allWindows()) {
        auto *popup = qobject_cast<QQuickWindow *>(candidate);
        if (!popup || !popup->isVisible()) continue;
        for (const QQuickItem *item : popup->contentItem()->childItems())
            if (QObject *owner = item->parent();
                owner && (owner->inherits("QQuickFileDialogImpl") || owner->inherits("QQuickFolderDialogImpl")))
                return owner;
    }
    return nullptr;
}

// Answers the open file or folder dialog; cancels it when no file is named.
void choose(const QJsonObject &request) {
    QObject *dialog = open_file_dialog(window()->contentItem());
    if (!dialog) fail(QStringLiteral("no file dialog is open"));
    if (request.value("files").toArray().isEmpty()) {
        QMetaObject::invokeMethod(dialog, "reject");
        return;
    }
    const QList<QUrl> urls = urls_of(request);
    const bool folder = dialog->inherits("QQuickFolderDialog");
    if (urls.size() > 1) fail(QStringLiteral("one file at a time here; drop several instead"));
    if (QFileInfo(urls.first().toLocalFile()).isDir() != folder)
        fail(folder ? QStringLiteral("this dialog wants a folder") : QStringLiteral("this dialog wants a file"));
    QObject *popup = file_dialog_popup();
    if (!popup) fail(QStringLiteral("this is the system's own file panel; start without --window"));
    popup->setProperty(folder ? "selectedFolder" : "selectedFile", urls.first());
    QMetaObject::invokeMethod(dialog, "accept");
}

// ---- reading ----

QJsonValue readable(const QVariant &value) {
    const QJsonValue json = QJsonValue::fromVariant(value);
    // Models hand their lists to QML as JSON text.
    if (json.isString()) {
        const QString text = json.toString();
        if (text.startsWith(QLatin1Char('{')) || text.startsWith(QLatin1Char('['))) {
            const QJsonDocument doc = QJsonDocument::fromJson(text.toUtf8());
            if (doc.isObject()) return doc.object();
            if (doc.isArray()) return doc.array();
        }
    }
    return json;
}

QJsonValue get(const QJsonObject &request) {
    const QString path = request.value("path").toString();
    const QString name = path.section(QLatin1Char('.'), 0, 0);
    const QString property = path.section(QLatin1Char('.'), 1);
    static const QRegularExpression secret(QStringLiteral("password|secret|token"),
                                           QRegularExpression::CaseInsensitiveOption);
    QObject *object = name == QLatin1String("Window")
                          ? static_cast<QObject *>(window())
                          : current_engine()->singletonInstance<QObject *>("com.skradle.app", name);
    if (!object) fail(QStringLiteral("no singleton is called %1").arg(name));
    const QMetaObject *meta = object->metaObject();
    if (!property.isEmpty()) {
        if (secret.match(property).hasMatch()) fail(QStringLiteral("%1 is not readable").arg(path));
        const int index = meta->indexOfProperty(property.toUtf8().constData());
        if (index < 0) fail(QStringLiteral("%1 has no property %2").arg(name, property));
        return readable(meta->property(index).read(object));
    }
    QJsonObject all;
    const int first = name == QLatin1String("Window") ? QQuickWindow::staticMetaObject.propertyCount()
                                                      : QObject::staticMetaObject.propertyCount();
    for (int i = first; i < meta->propertyCount(); ++i) {
        const QMetaProperty p = meta->property(i);
        const QString key = QString::fromLatin1(p.name());
        if (!secret.match(key).hasMatch()) all[key] = readable(p.read(object));
    }
    return all;
}

QJsonObject grab(const QJsonObject &request) {
    QQuickWindow *win = window();
    const QString path = request.value("file").toString();
    QImage image = win->grabWindow();
    if (request.contains("ref")) {
        QQuickItem *item = item_of(request);
        reveal(item);
        image = win->grabWindow();
        const qreal scale = image.width() / qreal(win->width());
        const QRectF box = item->mapRectToScene(QRectF(0, 0, item->width(), item->height())).adjusted(-8, -8, 8, 8);
        image = image.copy(QRectF(box.topLeft() * scale, box.size() * scale).toRect().intersected(image.rect()));
    }
    QFileInfo(path).dir().mkpath(QStringLiteral("."));
    if (image.isNull() || !image.save(path)) fail(QStringLiteral("could not save %1").arg(path));
    return {{"file", path}, {"width", image.width()}, {"height", image.height()}};
}

void call_window(const char *method, const QVariant &argument) {
    if (!QMetaObject::invokeMethod(window(), method, Q_ARG(QVariant, argument)))
        fail(QStringLiteral("the window has no %1").arg(QString::fromLatin1(method)));
}

QJsonValue answer(const QJsonObject &request) {
    const QString command = request.value("cmd").toString();
    if (command == QLatin1String("tree")) return tree();
    if (command == QLatin1String("events")) return take_notes();
    if (command == QLatin1String("click")) return click(request), QJsonValue();
    if (command == QLatin1String("press")) return press(request), QJsonValue();
    if (command == QLatin1String("type")) return type_text(request), QJsonValue();
    if (command == QLatin1String("key")) return key(request), QJsonValue();
    if (command == QLatin1String("scroll")) return scroll(request);
    if (command == QLatin1String("drop")) return drop(request), QJsonValue();
    if (command == QLatin1String("choose")) return choose(request), QJsonValue();
    if (command == QLatin1String("get")) return get(request);
    if (command == QLatin1String("grab")) return grab(request);
    if (command == QLatin1String("go")) {
        const int page = request.value("page").toInt();
        call_window("go", page);
        if (window()->property("current").toInt() != page)
            fail(QStringLiteral("that page is hidden (Settings > General shows it)"));
        return QJsonValue();
    }
    if (command == QLatin1String("state")) {
        if (!g_sample) fail(QStringLiteral("named states need sample data (start with --sample)"));
        return call_window("setupShot", request.value("name").toString()), QJsonValue();
    }
    if (command == QLatin1String("resize")) {
        QQuickWindow *win = window();
        win->resize(qMax(request.value("width").toInt(), win->minimumWidth()),
                    qMax(request.value("height").toInt(), win->minimumHeight()));
        return QJsonObject{{"width", win->width()}, {"height", win->height()}};
    }
    if (command == QLatin1String("quit")) {
        // After the reply has left.
        QTimer::singleShot(50, QCoreApplication::instance(), [] { quit_app(0); });
        return QJsonValue();
    }
    fail(QStringLiteral("unknown command %1").arg(command));
}

// Off screen there is no window manager to give the main window the focus, at the start and after a file dialog.
void keep_focus() {
    if (QGuiApplication::platformName() != QLatin1String("offscreen")) return;
    QQuickWindow *win = window();
    if (QGuiApplication::focusWindow() != win && !open_file_dialog(win->contentItem())) win->requestActivate();
}

void serve(QLocalSocket *client) {
    while (client->canReadLine()) {
        const QJsonObject request = QJsonDocument::fromJson(client->readLine()).object();
        QJsonObject reply{{"id", request.value("id")}};
        try {
            reply["result"] = answer(request);
            keep_focus();
            reply["ok"] = true;
        } catch (const Failure &failure) {
            reply["ok"] = false;
            reply["error"] = failure.text;
        }
        client->write(QJsonDocument(reply).toJson(QJsonDocument::Compact) + '\n');
        client->flush();
    }
}

}  // namespace

void prepare_control() {
    g_control = true;
    QAccessible::setActive(true);
}

QString start_control(const QString &name, int idle_minutes, bool sample) {
    g_sample = sample;
    auto *server = new QLocalServer(QCoreApplication::instance());
    QLocalServer::removeServer(name);
    server->setSocketOptions(QLocalServer::UserAccessOption);
    if (!server->listen(name)) return QString();
    auto *idle = new QTimer(server);
    idle->setSingleShot(true);
    idle->setInterval(idle_minutes * 60 * 1000);
    QObject::connect(idle, &QTimer::timeout, server, [] { quit_app(0); });
    if (idle_minutes > 0) idle->start();
    QObject::connect(server, &QLocalServer::newConnection, server, [server, idle] {
        while (QLocalSocket *client = server->nextPendingConnection()) {
            QObject::connect(client, &QLocalSocket::disconnected, client, &QObject::deleteLater);
            QObject::connect(client, &QLocalSocket::readyRead, client, [client, idle] {
                if (idle->isActive()) idle->start();
                serve(client);
            });
        }
    });
    // Addresses and folders the app would open in another program are noted instead (`AppEnv.heldBackUrl`).
    if (QObject *env = current_engine()->singletonInstance<QObject *>("com.skradle.app", "AppEnv"))
        for (const char *scheme : {"http", "https", "file", "steam", "mailto"})
            QDesktopServices::setUrlHandler(QString::fromLatin1(scheme), env, "heldBackUrl");
    keep_focus();
    return server->fullServerName();
}

void control_event(const QString &kind, const QString &text) {
    if (!g_control || text.isEmpty()) return;
    const QMutexLocker lock(&g_notes_lock);
    g_notes.append({kind, text});
    if (g_notes.size() > 500) g_notes.removeFirst();
}

}  // namespace skradle
