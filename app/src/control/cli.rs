//! `skradle ctl`: control mode from a terminal.

use std::io::Read;
use std::path::PathBuf;

use super::client::{Session, Start};
use super::verbs::{self, Call};

fn help() -> String {
    format!(
        r#"skradle ctl [--session NAME | --profile DIR] COMMAND

  start [--sample] [--window] [--scheme light|dark] [--size WxH] [--full-motion] [--allow-game] [--idle-minutes N]
                                  starts a separate SKradle off screen, with its own empty folders
  stop                            ends it and removes its folders (a --profile folder is kept)
  script [FILE]                   one command per line, from FILE or standard input; stops at the first failure
{}"#,
        verbs::HELP
    )
}

/// `--session` and `--profile`, and the rest of the arguments.
fn session_of(args: &[String]) -> Result<(Session, &[String]), String> {
    let mut name = "default".to_owned();
    let mut profile = None;
    let mut rest = args;
    loop {
        match rest {
            [flag, value, tail @ ..] if flag == "--session" => {
                name.clone_from(value);
                rest = tail;
            }
            [flag, value, tail @ ..] if flag == "--profile" => {
                profile = Some(PathBuf::from(value));
                rest = tail;
            }
            _ => return Ok((Session::new(&name, profile)?, rest)),
        }
    }
}

pub fn parse_start(args: &[String]) -> Result<Start, String> {
    let mut start = Start::default();
    let mut args = args.iter();
    while let Some(arg) = args.next() {
        match arg.as_str() {
            "--sample" => start.sample = true,
            "--window" => start.window = true,
            "--full-motion" => start.full_motion = true,
            "--allow-game" => start.flags.push(arg.clone()),
            "--scheme" | "--size" | "--idle-minutes" => {
                let value = args.next().ok_or(format!("{arg} needs a value"))?;
                start.flags.extend([arg.clone(), value.clone()]);
            }
            other => return Err(format!("start does not know {other}")),
        }
    }
    Ok(start)
}

pub fn run(args: &[String]) -> i32 {
    match execute(args) {
        Ok((text, ok)) => {
            println!("{}", text.trim_end());
            i32::from(!ok)
        }
        Err(e) => {
            eprintln!("skradle ctl: {e}");
            1
        }
    }
}

fn execute(args: &[String]) -> Result<(String, bool), String> {
    let (session, rest) = session_of(args)?;
    let done = |text: String| Ok((text, true));
    match rest.first().map(String::as_str) {
        None | Some("help" | "--help" | "-h") => done(help()),
        Some("start") => {
            session.start(&parse_start(&rest[1..])?)?;
            done(format!("running; files in {}", session.dir().display()))
        }
        Some("stop") => session.stop().and_then(|()| done("stopped".into())),
        Some("script") => {
            let text = match rest.get(1) {
                Some(file) => std::fs::read_to_string(file).map_err(|e| format!("{file}: {e}"))?,
                None => {
                    let mut text = String::new();
                    std::io::stdin().read_to_string(&mut text).map_err(|e| e.to_string())?;
                    text
                }
            };
            let (reply, ok) = verbs::script(&session, &text);
            Ok((reply.text, ok))
        }
        Some(_) => done(verbs::run(&session, &Call::parse(rest)?)?.text),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn words(line: &str) -> Vec<String> {
        verbs::split(line).unwrap()
    }

    #[test]
    fn the_session_comes_first() {
        let args = words("--session two click Save");
        let (session, rest) = session_of(&args).unwrap();
        assert!(session.dir().ends_with("two"));
        assert_eq!(rest, ["click", "Save"]);
        assert!(session_of(&words("--session ../x stop")).is_err());
    }

    #[test]
    fn start_options() {
        let start = parse_start(&words("--sample --size 900x600 --allow-game")).unwrap();
        assert!(start.sample && !start.window);
        assert_eq!(start.flags, ["--size", "900x600", "--allow-game"]);
        assert!(parse_start(&words("--size")).is_err() && parse_start(&words("--shots x")).is_err());
    }
}
