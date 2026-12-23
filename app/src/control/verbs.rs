//! The commands, in the one spelling `skradle ctl` and the MCP server share: `click "Add mods" --nth 2`.

use std::path::PathBuf;
use std::time::{Duration, Instant};

use serde_json::{json, Value};

use super::client::{Client, Session};
use super::tree::Window;

pub const HELP: &str = r##"  snapshot [--find TEXT]          what is on screen, one element per line: #number role "name" = "value" [states]
  click TARGET [--right] [--shift] [--ctrl] [--alt]
  hover TARGET                    move the pointer there (tooltips)
  press TARGET                    the screen reader's press action, without a pointer
  type TEXT [--into TARGET] [--replace]
  key KEYS                        Escape, Return, Ctrl+3, Shift+Tab, ... (Ctrl is Command on macOS)
  scroll top|bottom|up|down [--at TARGET]   or   scroll TARGET
  drop FILE... [--at TARGET]      drop files on the window
  choose [FILE]                   answer an open file or folder dialog; without FILE, cancel it
  go home|servers|mods|tools|settings
  resize WxH
  state NAME                      a named screenshot state (only with --sample; names: shotNames in Main.qml)
  wait TEXT [--gone] [--timeout SECONDS]    until TEXT is (not) on screen; fails after 10 s
  wait --get PATH --equals VALUE
  get PATH                        a model value: ModsModel, ModsModel.busy, Window.current
  log [LINES]                     the end of SKradle's log
  grab [FILE] [--of TARGET]       a picture of the window or of one element

TARGET is a number from a snapshot (#12) or a name, with a role if needed (button:Save); add --nth N when several match.
Every action waits until the window is still, then prints what changed (+ new, - gone) and what happened (!)."##;

#[derive(Debug, Default, PartialEq)]
pub struct Reply {
    pub text: String,
    pub picture: Option<PathBuf>,
}

#[derive(Debug, Default, PartialEq)]
pub struct Call {
    pub verb: String,
    pub words: Vec<String>,
    pub options: Vec<(String, String)>,
}

/// Options that take a value; the others are switches.
const WITH_VALUE: [&str; 9] = ["nth", "into", "at", "of", "timeout", "get", "equals", "find", "lines"];
const SWITCHES: [&str; 6] = ["right", "shift", "ctrl", "alt", "replace", "gone"];

impl Call {
    pub fn parse(words: &[String]) -> Result<Self, String> {
        let mut words = words.iter();
        let mut call = Call { verb: words.next().ok_or("no command")?.clone(), ..Call::default() };
        while let Some(word) = words.next() {
            match word.strip_prefix("--") {
                // Everything after a bare `--` is text, so any text can be typed.
                Some("") => call.words.extend(words.by_ref().cloned()),
                Some(name) if WITH_VALUE.contains(&name) => {
                    let value = words.next().ok_or(format!("--{name} needs a value"))?;
                    call.options.push((name.to_owned(), value.clone()));
                }
                Some(name) if SWITCHES.contains(&name) => call.options.push((name.to_owned(), String::new())),
                Some(name) => return Err(format!("unknown option --{name}")),
                None => call.words.push(word.clone()),
            }
        }
        Ok(call)
    }

    fn option(&self, name: &str) -> Option<&str> {
        self.options.iter().find(|(n, _)| n == name).map(|(_, v)| v.as_str())
    }

    fn has(&self, name: &str) -> bool {
        self.option(name).is_some()
    }

    fn number<T: std::str::FromStr>(&self, name: &str) -> Result<Option<T>, String> {
        self.option(name).map(|v| v.parse().map_err(|_| format!("--{name} needs a number, not {v:?}"))).transpose()
    }

    fn one(&self, what: &str) -> Result<&str, String> {
        match self.words.as_slice() {
            [one] => Ok(one),
            [] => Err(format!("{} needs {what}", self.verb)),
            _ => Err(format!("{} takes one {what}; put quotes around it", self.verb)),
        }
    }
}

/// Splits a line into words: spaces separate, single and double quotes group, `\"` is a quote inside double quotes.
/// A line that starts with `#` and a space is a comment.
pub fn split(line: &str) -> Result<Vec<String>, String> {
    let line = line.trim();
    if line == "#" || line.starts_with("# ") {
        return Ok(Vec::new());
    }
    let mut out = Vec::new();
    let mut word: Option<String> = None;
    let mut quote = None;
    let mut chars = line.chars().peekable();
    while let Some(c) = chars.next() {
        match (c, quote) {
            ('\\', Some('"')) if chars.peek() == Some(&'"') => {
                word.get_or_insert_default().push(chars.next().unwrap_or(c))
            }
            (c, Some(q)) if c == q => quote = None,
            (c, Some(_)) => word.get_or_insert_default().push(c),
            ('"' | '\'', None) => {
                quote = Some(c);
                word.get_or_insert_default();
            }
            (c, None) if c.is_whitespace() => out.extend(word.take()),
            (c, None) => word.get_or_insert_default().push(c),
        }
    }
    if quote.is_some() {
        return Err(format!("a quote is not closed: {line}"));
    }
    out.extend(word);
    Ok(out)
}

/// Runs one command per line and stops at the first that fails; the text so far is in both results.
pub fn script(session: &Session, text: &str) -> (Reply, bool) {
    let mut all = Reply::default();
    for line in text.lines() {
        let result = split(line).and_then(|words| {
            if words.is_empty() {
                return Ok(None);
            }
            run(session, &Call::parse(&words)?).map(Some)
        });
        match result {
            Ok(None) => {}
            Ok(Some(reply)) => {
                all.text.push_str(&format!("> {}\n{}\n", line.trim(), reply.text));
                all.picture = reply.picture.or(all.picture);
            }
            Err(e) => {
                all.text.push_str(&format!("> {}\nFAILED: {e}\n", line.trim()));
                return (all, false);
            }
        }
    }
    (all, true)
}

const PAGES: [&str; 5] = ["home", "servers", "mods", "tools", "settings"];
const MOST_CHANGES: usize = 60;

pub fn run(session: &Session, call: &Call) -> Result<Reply, String> {
    if call.verb == "log" {
        let lines = call.words.first().map_or(Ok(40), |n| n.parse().map_err(|_| "log takes a number of lines"))?;
        return Ok(Reply { text: session.log(lines)?, picture: None });
    }
    let mut client = session.connect()?;
    match call.verb.as_str() {
        "snapshot" => {
            let window = client.settled()?;
            let mut text = window.render(call.option("find"));
            append_events(&mut client, &mut text)?;
            Ok(Reply { text, picture: None })
        }
        "get" => {
            let value = client.request("get", json!({ "path": call.one("name")? }))?;
            Ok(Reply { text: shown(&value), picture: None })
        }
        "wait" => wait(&mut client, call),
        "grab" => grab(session, &mut client, call),
        _ => act(&mut client, call),
    }
}

fn shown(value: &Value) -> String {
    match value {
        Value::String(s) => s.clone(),
        other => serde_json::to_string_pretty(other).unwrap_or_default(),
    }
}

fn append_events(client: &mut Client, text: &mut String) -> Result<(), String> {
    for event in client.events()? {
        if !text.is_empty() {
            text.push('\n');
        }
        text.push_str(&event);
    }
    Ok(())
}

fn wait(client: &mut Client, call: &Call) -> Result<Reply, String> {
    let seconds: f64 = call.number("timeout")?.unwrap_or(10.0);
    let deadline = Instant::now() + Duration::from_secs_f64(seconds.clamp(0.0, 600.0));
    let start = Instant::now();
    let gone = call.has("gone");
    let model = call.option("get");
    let text =
        if model.is_some() { call.option("equals").ok_or("wait --get needs --equals")? } else { call.one("text")? };
    loop {
        let (met, now) = match model {
            Some(path) => {
                let value = shown(&client.request("get", json!({ "path": path }))?);
                (value == text, value)
            }
            None => (client.window()?.contains(text), String::new()),
        };
        if met != gone {
            let mut text = format!("ok after {:.1} s", start.elapsed().as_secs_f64());
            append_events(client, &mut text)?;
            return Ok(Reply { text, picture: None });
        }
        if Instant::now() > deadline {
            let what = match model {
                Some(path) => format!("{path} is {now:?}, not {text:?}"),
                None => format!("{text:?} is {} on screen", if gone { "still" } else { "not" }),
            };
            return Err(format!("{what} after {seconds} s"));
        }
        std::thread::sleep(Duration::from_millis(100));
    }
}

fn grab(session: &Session, client: &mut Client, call: &Call) -> Result<Reply, String> {
    let window = client.settled()?;
    let file = match call.words.as_slice() {
        [] => {
            let folder = session.dir().join("grabs");
            let count = std::fs::read_dir(&folder).map_or(0, |d| d.count());
            folder.join(format!("{}.png", count + 1))
        }
        [file] => std::path::absolute(file).map_err(|e| e.to_string())?,
        _ => return Err("grab takes one file".into()),
    };
    let mut fields = json!({ "file": file });
    if let Some(of) = call.option("of") {
        fields["ref"] = window.find(of, call.number("nth")?)?.into();
    }
    let done = client.request("grab", fields)?;
    Ok(Reply { text: format!("{} ({}x{})", file.display(), done["width"], done["height"]), picture: Some(file) })
}

fn act(client: &mut Client, call: &Call) -> Result<Reply, String> {
    let before = client.window()?;
    let (command, fields) = request_for(call, &before)?;
    let result = client.request(command, fields)?;
    let after = client.settled()?;
    let mut lines = after.changes_since(&before);
    let more = lines.len().saturating_sub(MOST_CHANGES);
    lines.truncate(MOST_CHANGES);
    if more > 0 {
        lines.push(format!("... and {more} more changes (snapshot shows all)"));
    }
    if !result.is_null() {
        lines.insert(0, result.to_string());
    }
    let mut text = lines.join("\n");
    append_events(client, &mut text)?;
    if text.is_empty() {
        text = "ok, nothing changed on screen".into();
    }
    Ok(Reply { text, picture: None })
}

/// The socket request a command stands for.
fn request_for(call: &Call, window: &Window) -> Result<(&'static str, Value), String> {
    let nth = call.number("nth")?;
    let find = |target: &str| window.find(target, nth);
    let absolute = |files: &[String]| -> Result<Vec<PathBuf>, String> {
        files.iter().map(|f| std::path::absolute(f).map_err(|e| format!("{f}: {e}"))).collect()
    };
    let modifiers: Vec<&str> = ["shift", "ctrl", "alt"].into_iter().filter(|m| call.has(m)).collect();
    Ok(match call.verb.as_str() {
        "click" | "hover" => (
            "click",
            json!({
                "ref": find(call.one("target")?)?,
                "button": if call.has("right") { "right" } else { "left" },
                "modifiers": modifiers,
                "hover": call.verb == "hover",
            }),
        ),
        "press" => ("press", json!({ "ref": find(call.one("target")?)? })),
        "type" => {
            let mut fields = json!({ "text": call.one("text")?, "replace": call.has("replace") });
            if let Some(into) = call.option("into") {
                fields["ref"] = find(into)?.into();
            }
            ("type", fields)
        }
        "key" => ("key", json!({ "key": call.one("key")? })),
        "scroll" => {
            let to = call.one("place")?;
            if !matches!(to, "top" | "bottom" | "up" | "down") {
                return Ok(("scroll", json!({ "ref": find(to)? })));
            }
            let mut fields = json!({ "to": to });
            if let Some(at) = call.option("at") {
                fields["ref"] = find(at)?.into();
            }
            ("scroll", fields)
        }
        "drop" => {
            let mut fields = json!({ "files": absolute(&call.words)? });
            if let Some(at) = call.option("at") {
                fields["ref"] = find(at)?.into();
            }
            ("drop", fields)
        }
        "choose" => ("choose", json!({ "files": absolute(&call.words)? })),
        "go" => {
            let page = call.one("page")?;
            let index = PAGES.iter().position(|p| *p == page).ok_or(format!("the pages are {}", PAGES.join(", ")))?;
            ("go", json!({ "page": index }))
        }
        "state" => ("state", json!({ "name": call.one("name")? })),
        "resize" => {
            let size = call.one("size")?;
            let parsed = size.split_once('x').and_then(|(w, h)| Some((w.parse::<i32>().ok()?, h.parse::<i32>().ok()?)));
            let (width, height) = parsed.ok_or("a size looks like 900x600")?;
            ("resize", json!({ "width": width, "height": height }))
        }
        other => return Err(format!("unknown command {other}")),
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn call(line: &str) -> Call {
        Call::parse(&split(line).unwrap()).unwrap()
    }

    #[test]
    fn lines_split_like_a_shell() {
        assert_eq!(split(r#"click "Add mods" --nth 2"#).unwrap(), ["click", "Add mods", "--nth", "2"]);
        assert_eq!(split(r#"type 'say "hi"' ''"#).unwrap(), ["type", "say \"hi\"", ""]);
        assert_eq!(split(r#"drop "C:\new\a.zip" "a \"b\"""#).unwrap(), ["drop", r"C:\new\a.zip", "a \"b\""]);
        assert_eq!(split("click #12").unwrap(), ["click", "#12"]);
        assert!(split("# a comment").unwrap().is_empty() && split("  ").unwrap().is_empty());
        assert!(split("click \"open").is_err());
    }

    #[test]
    fn options_are_checked() {
        let c = call("type hello --into Search --replace");
        assert_eq!((c.words, c.options.len()), (vec!["hello".to_owned()], 2));
        assert_eq!(call("type -- --right").words, ["--right"]);
        let bad = |line: &str| Call::parse(&split(line).unwrap()).is_err();
        assert!(bad("click a --what") && bad("click a --nth") && Call::parse(&[]).is_err());
    }

    #[test]
    fn commands_become_requests() {
        let window: Window = serde_json::from_value(json!({ "width": 1, "height": 1, "popups": [], "tree": [
            { "ref": 4, "role": "Button", "name": "Save" }, { "ref": 5, "role": "EditableText", "name": "Name" },
        ]}))
        .unwrap();
        let of = |line: &str| request_for(&call(line), &window);
        let (command, fields) = of("click Save --ctrl").unwrap();
        assert_eq!((command, &fields["ref"], &fields["modifiers"]), ("click", &json!(4), &json!(["ctrl"])));
        assert_eq!(of("hover #9").unwrap().1["hover"], true);
        assert_eq!(of("type x --into Name").unwrap().1["ref"], 5);
        assert_eq!(of("go mods").unwrap(), ("go", json!({ "page": 2 })));
        assert_eq!(of("scroll Save").unwrap().1, json!({ "ref": 4 }));
        assert_eq!(of("scroll down").unwrap().1, json!({ "to": "down" }));
        assert_eq!(of("resize 900x600").unwrap().1, json!({ "width": 900, "height": 600 }));
        assert!(std::path::Path::new(of("drop a.zip").unwrap().1["files"][0].as_str().unwrap()).is_absolute());
        for bad in ["go nowhere", "click", "click a b", "resize big", "fly", "click Missing", "click Save --nth x"] {
            assert!(of(bad).is_err(), "{bad}");
        }
    }
}
