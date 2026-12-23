//! `skradle mcp`: control mode as a Model Context Protocol server on standard input and output (JSON-RPC, one message
//! per line). Only protocol messages may go to standard output.

use std::io::{BufRead, Write};

use base64::Engine as _;
use serde_json::{json, Value};

use super::client::Session;
use super::verbs::{self, Call, Reply};

const PROTOCOL: &str = "2025-06-18";

/// This server's own session, so a `skradle ctl` one next to it is left alone.
struct Server {
    session: Session,
    started: bool,
}

fn tools() -> Value {
    let none = json!({ "type": "object", "properties": {} });
    json!([
        {
            "name": "skradle_start",
            "description": "Starts a separate SKradle off screen, with its own empty folders: no window, no mouse, and \
                the player's settings, mods and game stay untouched. Starting the game, opening links and folders are \
                reported instead of done.",
            "inputSchema": { "type": "object", "properties": {
                "sample": { "type": "boolean", "description": "Sample data: a pretended game, mods, servers and news, no network. Needed for the 'state' command." },
                "scheme": { "type": "string", "enum": ["light", "dark"] },
                "size": { "type": "string", "description": "Window size, for example 900x600." }
            }}
        },
        {
            "name": "skradle_run",
            "description": format!("Runs commands in the started SKradle, one per line; stops at the first that fails.\n{}", verbs::HELP),
            "inputSchema": { "type": "object", "required": ["script"], "properties": {
                "script": { "type": "string", "description": "For example: go mods\nclick \"Damage Numbers\"\nwait \"Turn on\"" }
            }}
        },
        {
            "name": "skradle_snapshot",
            "description": "What is on screen, as text. Prefer this to a picture.",
            "inputSchema": { "type": "object", "properties": {
                "find": { "type": "string", "description": "Only the lines that contain this." }
            }}
        },
        {
            "name": "skradle_grab",
            "description": "A picture of the window or of one element, for questions about looks.",
            "inputSchema": { "type": "object", "properties": {
                "of": { "type": "string", "description": "An element's number or name." }
            }}
        },
        { "name": "skradle_stop", "description": "Ends the started SKradle and removes its folders.", "inputSchema": none }
    ])
}

impl Server {
    fn call(&mut self, name: &str, args: &Value) -> Result<(Reply, bool), String> {
        let text = |key: &str| args[key].as_str().map(str::to_owned);
        let say = |text: &str| Ok((Reply { text: text.into(), picture: None }, true));
        let single = |verb: &str, option: &str, value: Option<String>| Call {
            verb: verb.into(),
            words: Vec::new(),
            options: value.map(|v| (option.to_owned(), v)).into_iter().collect(),
        };
        match name {
            "skradle_start" => {
                let mut flags = Vec::new();
                for key in ["scheme", "size"] {
                    if let Some(value) = text(key) {
                        flags.extend([format!("--{key}"), value]);
                    }
                }
                if args["sample"].as_bool() == Some(true) {
                    flags.push("--sample".into());
                }
                self.session.start(&super::cli::parse_start(&flags)?)?;
                self.started = true;
                let samples = self.session.dir().join("samples");
                say(&format!("running; mod files to drop are in {}", samples.display()))
            }
            "skradle_run" => Ok(verbs::script(&self.session, &text("script").ok_or("script is missing")?)),
            "skradle_snapshot" => Ok((verbs::run(&self.session, &single("snapshot", "find", text("find")))?, true)),
            "skradle_grab" => Ok((verbs::run(&self.session, &single("grab", "of", text("of")))?, true)),
            "skradle_stop" => {
                self.session.stop()?;
                self.started = false;
                say("stopped")
            }
            other => Err(format!("unknown tool {other}")),
        }
    }

    /// The reply to one message; `None` for a notification.
    fn answer(&mut self, message: &Value) -> Option<Value> {
        let id = message.get("id").filter(|id| !id.is_null())?;
        let params = &message["params"];
        let result = match message["method"].as_str().unwrap_or_default() {
            "initialize" => json!({
                "protocolVersion": params["protocolVersion"].as_str().unwrap_or(PROTOCOL),
                "capabilities": { "tools": {} },
                "serverInfo": { "name": "skradle", "version": env!("CARGO_PKG_VERSION") },
                "instructions": "Drives a separate, off-screen SKradle. Start it, then use skradle_run; its replies say what changed, so pictures are rarely needed.",
            }),
            "ping" => json!({}),
            "tools/list" => json!({ "tools": tools() }),
            "tools/call" => {
                let (reply, ok) = self
                    .call(params["name"].as_str().unwrap_or_default(), &params["arguments"])
                    .unwrap_or_else(|e| (Reply { text: e, picture: None }, false));
                let mut content = vec![json!({ "type": "text", "text": reply.text })];
                if let Some(bytes) = reply.picture.and_then(|p| std::fs::read(p).ok()) {
                    let data = base64::engine::general_purpose::STANDARD.encode(bytes);
                    content.push(json!({ "type": "image", "data": data, "mimeType": "image/png" }));
                }
                json!({ "content": content, "isError": !ok })
            }
            other => {
                let error = json!({ "code": -32601, "message": format!("unknown method {other}") });
                return Some(json!({ "jsonrpc": "2.0", "id": id, "error": error }));
            }
        };
        Some(json!({ "jsonrpc": "2.0", "id": id, "result": result }))
    }
}

pub fn run() -> i32 {
    let session = match Session::new(&format!("mcp-{}", std::process::id()), None) {
        Ok(session) => session,
        Err(e) => {
            eprintln!("skradle mcp: {e}");
            return 1;
        }
    };
    let mut server = Server { session, started: false };
    let mut out = std::io::stdout();
    for line in std::io::stdin().lock().lines() {
        let Ok(line) = line else { break };
        if line.trim().is_empty() {
            continue;
        }
        let reply = match serde_json::from_str::<Value>(&line) {
            Ok(message) => server.answer(&message),
            Err(e) => {
                Some(json!({ "jsonrpc": "2.0", "id": null, "error": { "code": -32700, "message": e.to_string() } }))
            }
        };
        if let Some(reply) = reply {
            if writeln!(out, "{reply}").and_then(|()| out.flush()).is_err() {
                break;
            }
        }
    }
    if server.started {
        let _ = server.session.stop();
    }
    0
}

#[cfg(test)]
mod tests {
    use super::*;

    fn server() -> Server {
        Server { session: Session::new("unit-test-never-started", None).unwrap(), started: false }
    }

    #[test]
    fn the_handshake_and_the_tool_list() {
        let mut s = server();
        let hello =
            json!({ "jsonrpc": "2.0", "id": 0, "method": "initialize", "params": { "protocolVersion": "2025-03-26" } });
        let reply = s.answer(&hello).unwrap();
        assert_eq!((&reply["id"], &reply["result"]["protocolVersion"]), (&json!(0), &json!("2025-03-26")));
        assert!(s.answer(&json!({ "jsonrpc": "2.0", "method": "notifications/initialized" })).is_none());
        let list = s.answer(&json!({ "id": "a", "method": "tools/list" })).unwrap();
        for tool in list["result"]["tools"].as_array().unwrap() {
            assert!(tool["name"].is_string() && tool["inputSchema"]["type"] == "object");
        }
        assert_eq!(s.answer(&json!({ "id": 1, "method": "nope" })).unwrap()["error"]["code"], -32601);
    }

    #[test]
    fn a_failed_tool_is_an_answer_not_a_protocol_error() {
        let ask = json!({ "id": 2, "method": "tools/call", "params": { "name": "skradle_snapshot", "arguments": {} } });
        let reply = server().answer(&ask).unwrap();
        assert_eq!(reply["result"]["isError"], true);
        assert!(reply["result"]["content"][0]["text"].as_str().unwrap().contains("no controlled SKradle"));
    }
}
