//! The window as a client sees it: elements with a role, a name, a value and states, as text, by name and as changes.

use serde::Deserialize;

#[derive(Debug, Clone, Default, PartialEq, Deserialize)]
pub struct Node {
    #[serde(rename = "ref")]
    pub number: i64,
    pub role: String,
    #[serde(default)]
    pub name: String,
    #[serde(default)]
    pub about: String,
    #[serde(default)]
    pub value: String,
    #[serde(default)]
    pub states: Vec<String>,
    #[serde(default)]
    pub children: Vec<Node>,
}

#[derive(Debug, Clone, Default, PartialEq, Deserialize)]
pub struct Popup {
    pub modal: bool,
    pub tree: Vec<Node>,
}

#[derive(Debug, Clone, Default, PartialEq, Deserialize)]
pub struct Window {
    pub width: i64,
    pub height: i64,
    pub tree: Vec<Node>,
    pub popups: Vec<Popup>,
}

/// What a request names: an element's number, or its name with an optional role (`button:Save`; `field:` is any
/// field).
#[derive(Debug, PartialEq)]
enum Target<'a> {
    Number(i64),
    Name { role: Option<&'a str>, name: &'a str },
}

const LONGEST_VALUE: usize = 300;
/// With more elements gone than this, only their number is told.
const MOST_GONE: usize = 12;

impl Node {
    fn kind(&self) -> String {
        match self.role.as_str() {
            "StaticText" => "text".into(),
            "EditableText" => "field".into(),
            "PopupMenu" => "menu".into(),
            "AlertMessage" => "toast".into(),
            other => other.to_lowercase(),
        }
    }

    fn is_control(&self) -> bool {
        !matches!(
            self.role.as_str(),
            "StaticText" | "Heading" | "Client" | "Grouping" | "Pane" | "Graphic" | "List" | "ToolTip" | "Dialog"
        )
    }

    /// One line; `states` leaves out what scrolling and focus change when `stable`.
    fn line(&self, stable: bool) -> String {
        let mut out = format!("{} {:?}", self.kind(), self.name);
        if !self.value.is_empty() {
            let mut value: String = self.value.chars().take(LONGEST_VALUE).collect();
            if value.len() < self.value.len() {
                value.push_str("...");
            }
            out.push_str(&format!(" = {value:?}"));
        }
        if !self.about.is_empty() {
            out.push_str(&format!(" ({})", self.about));
        }
        for state in &self.states {
            if !(stable && matches!(state.as_str(), "out-of-view" | "focused")) {
                out.push_str(&format!(" [{state}]"));
            }
        }
        out
    }

    fn write(&self, depth: usize, out: &mut Vec<String>) {
        out.push(format!("{}#{} {}", "  ".repeat(depth), self.number, self.line(false)));
        for child in &self.children {
            child.write(depth + 1, out);
        }
    }

    fn each<'a>(&'a self, visit: &mut impl FnMut(&'a Node)) {
        visit(self);
        for child in &self.children {
            child.each(visit);
        }
    }
}

/// `Add mods…` and `add mods...` are the same name.
fn plain(name: &str) -> String {
    name.replace('\u{2026}', "...").to_lowercase()
}

fn parse_target(text: &str) -> Target<'_> {
    if let Ok(number) = text.strip_prefix('#').unwrap_or(text).parse() {
        return Target::Number(number);
    }
    match text.split_once(':') {
        Some((role, name)) if !role.is_empty() && role.chars().all(|c| c.is_ascii_lowercase()) => {
            Target::Name { role: Some(role), name }
        }
        _ => Target::Name { role: None, name: text },
    }
}

impl Window {
    /// What the player can reach: with a modal dialog open, only it and what is above it.
    fn reachable(&self) -> (Vec<&Node>, bool) {
        let modal = self.popups.iter().rposition(|p| p.modal);
        let page = if modal.is_none() { self.tree.as_slice() } else { &[] };
        let popups = &self.popups[modal.unwrap_or(0)..];
        (page.iter().chain(popups.iter().flat_map(|p| &p.tree)).collect(), modal.is_some())
    }

    fn nodes(&self) -> Vec<&Node> {
        Self::flat(self.reachable().0)
    }

    /// Everything, also what a dialog covers.
    fn all_nodes(&self) -> Vec<&Node> {
        Self::flat(self.tree.iter().chain(self.popups.iter().flat_map(|p| &p.tree)).collect())
    }

    fn flat(roots: Vec<&Node>) -> Vec<&Node> {
        let mut out = Vec::new();
        for root in roots {
            root.each(&mut |n| out.push(n));
        }
        out
    }

    /// The indented list. `find` keeps the lines that contain it.
    pub fn render(&self, find: Option<&str>) -> String {
        let (roots, modal) = self.reachable();
        let mut lines = Vec::new();
        for root in roots {
            root.write(0, &mut lines);
        }
        if let Some(find) = find {
            let find = plain(find);
            lines.retain(|l| plain(l).contains(&find));
            lines.iter_mut().for_each(|l| *l = l.trim_start().to_owned());
            if lines.is_empty() {
                lines.push("(nothing on screen matches)".into());
            }
        }
        if modal {
            lines.push("(the page behind the dialog is left out)".into());
        }
        lines.join("\n")
    }

    pub fn contains(&self, text: &str) -> bool {
        let text = plain(text);
        self.nodes().iter().any(|n| plain(&n.line(false)).contains(&text) || plain(&n.name).contains(&text))
    }

    /// The number of the one element `text` names: an exact name wins over the start of one, that over
    /// any part, and a control over plain text (a button "Reset..." next to its label "Reset").
    pub fn find(&self, text: &str, nth: Option<usize>) -> Result<i64, String> {
        let (role, name) = match parse_target(text) {
            Target::Number(number) => return Ok(number),
            Target::Name { role, name } => (role, plain(name)),
        };
        let of_role: Vec<&Node> = self.nodes().into_iter().filter(|n| role.is_none_or(|r| n.kind() == r)).collect();
        // Lower is a better match.
        let rank = |n: &Node| {
            let own = plain(&n.name);
            let (exact, start, part) = (own == name, own.starts_with(&name), own.contains(&name));
            match (n.is_control(), exact, start, part) {
                (true, true, ..) => Some(0),
                (true, _, true, _) => Some(1),
                (false, true, ..) => Some(2),
                (true, _, _, true) => Some(3),
                (false, _, true, _) => Some(4),
                (false, _, _, true) => Some(5),
                _ => None,
            }
        };
        let best = of_role.iter().filter_map(|n| rank(n)).min();
        let found: Vec<&Node> = of_role.into_iter().filter(|n| best.is_some() && rank(n) == best).collect();
        match (found.as_slice(), nth) {
            ([], _) => Err(format!("nothing here is called {text:?}")),
            (all, Some(n)) => {
                let node = n.checked_sub(1).and_then(|i| all.get(i));
                node.map(|n| n.number).ok_or(format!("only {} are called {text:?}", all.len()))
            }
            ([one], None) => Ok(one.number),
            (all, None) => {
                let list: Vec<String> =
                    all.iter().take(12).map(|n| format!("  #{} {}", n.number, n.line(false))).collect();
                Err(format!("{} elements match {text:?}; use a number or --nth:\n{}", all.len(), list.join("\n")))
            }
        }
    }

    /// What is new (`+`) and what is gone (`-`) since `before`. A list that was rebuilt with the same content is no
    /// change.
    pub fn changes_since(&self, before: &Window) -> Vec<String> {
        let mut old: Vec<String> = before.all_nodes().iter().map(|n| n.line(true)).collect();
        let mut added = Vec::new();
        for node in self.all_nodes() {
            let line = node.line(true);
            match old.iter().position(|o| *o == line) {
                Some(i) => {
                    old.remove(i);
                }
                None => added.push(format!("+ #{} {line}", node.number)),
            }
        }
        let mut lines: Vec<String> = if old.len() > MOST_GONE {
            vec![format!("- {} elements (another page or list)", old.len())]
        } else {
            old.into_iter().map(|l| format!("- {l}")).collect()
        };
        lines.append(&mut added);
        lines
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn window(json: &str) -> Window {
        serde_json::from_str(json).unwrap()
    }

    fn page() -> Window {
        window(
            r#"{"width":1180,"height":780,"popups":[],"tree":[
                {"ref":1,"role":"Heading","name":"Mods"},
                {"ref":2,"role":"PageTab","name":"Mods","states":["selected"]},
                {"ref":3,"role":"Grouping","name":"Damage Numbers","children":[
                    {"ref":4,"role":"CheckBox","name":"Damage Numbers","states":["off","out-of-view"]}]},
                {"ref":5,"role":"Button","name":"Add mods…"},
                {"ref":6,"role":"Button","name":"More"},
                {"ref":7,"role":"Button","name":"More"},
                {"ref":9,"role":"Button","name":"Clear search"},
                {"ref":10,"role":"StaticText","name":"Add mods"},
                {"ref":8,"role":"EditableText","name":"Search mods","value":"hud"}]}"#,
        )
    }

    #[test]
    fn names_find_the_control_a_player_means() {
        let w = page();
        assert_eq!(w.find("Mods", None), Ok(2), "the tab, not the heading");
        assert_eq!(w.find("heading:Mods", None), Ok(1));
        assert_eq!(w.find("damage", None), Ok(4), "the switch, not its row");
        assert_eq!(w.find("search", None), Ok(8), "not the button that ends in it");
        assert_eq!(w.find("add mods...", None), Ok(5));
        assert_eq!(w.find("add mods", None), Ok(5), "the button, not its label");
        assert_eq!(w.find("#7", None), Ok(7));
        assert_eq!(w.find("field:", None), Ok(8));
        assert_eq!(w.find("More", Some(2)), Ok(7));
        assert!(w.find("More", Some(3)).is_err() && w.find("More", Some(0)).is_err());
        let many = w.find("More", None).unwrap_err();
        assert!(many.contains("#6") && many.contains("#7"), "{many}");
        assert!(w.find("Nope", None).is_err());
    }

    #[test]
    fn a_modal_dialog_hides_the_page() {
        let mut w = page();
        w.popups = window(
            r#"{"width":1,"height":1,"tree":[],"popups":[
                {"modal":false,"tree":[{"ref":20,"role":"ToolTip","name":"Below"}]},
                {"modal":true,"tree":[{"ref":21,"role":"Dialog","name":"Turn on?","children":[
                    {"ref":22,"role":"Button","name":"Cancel"}]}]}]}"#,
        )
        .popups;
        assert_eq!(w.find("Cancel", None), Ok(22));
        assert!(w.find("Add mods", None).is_err() && !w.contains("Below"));
        let text = w.render(None);
        assert!(text.starts_with("#21 dialog \"Turn on?\"\n  #22 button \"Cancel\"") && text.contains("left out"));
        let changes = w.changes_since(&page());
        assert_eq!(changes, ["+ #20 tooltip \"Below\"", "+ #21 dialog \"Turn on?\"", "+ #22 button \"Cancel\""]);
    }

    #[test]
    fn changes_ignore_new_numbers_scrolling_and_focus() {
        let before = page();
        let mut after = page();
        after.tree[2].number = 90;
        after.tree[2].children[0] =
            Node { number: 91, states: vec!["off".into()], ..after.tree[2].children[0].clone() };
        after.tree[3].states = vec!["focused".into()];
        assert!(after.changes_since(&before).is_empty());
        after.tree[2].children[0].states = vec!["on".into()];
        assert_eq!(
            after.changes_since(&before),
            ["- checkbox \"Damage Numbers\" [off]", "+ #91 checkbox \"Damage Numbers\" [on]"]
        );
    }

    #[test]
    fn a_filtered_list_keeps_matching_lines() {
        assert_eq!(page().render(Some("HUD")), "#8 field \"Search mods\" = \"hud\"");
        assert!(page().contains("= \"hud\"") && page().contains("[off]"));
    }
}
