// Control mode (`skradle --control`, docs/automation.md): lets a program drive and inspect the running window over a
// local socket. Input is delivered inside the app, so the system's mouse, keyboard focus and window order stay alone.
#pragma once

#include <QtCore/QString>

namespace skradle {

// Call before the QML loads: Qt Quick Controls fill in roles and names only while accessibility is active.
void prepare_control();

// Starts listening under `name`; the app quits after `idle_minutes` without a request (0: never). `sample` allows the
// "state" request. Returns the socket's full name for the client, or an empty string on failure.
QString start_control(const QString &name, int idle_minutes, bool sample);

// Notes something the client should hear about (a toast, a QML warning, an opened address). Any thread; a no-op
// outside control mode.
void control_event(const QString &kind, const QString &text);

}  // namespace skradle
