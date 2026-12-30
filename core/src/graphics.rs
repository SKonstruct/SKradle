//! The graphics agent's JVM arguments, built from the Graphics page's settings.
//!
//! The agent (`skgfx-agent.jar`, from the `gethooked` repository) is a Java agent: `-javaagent:<jar>` plus
//! `-Dskgfx.*` system properties (see its `docs/skgfx.md` for what each one does). The page's anti-aliasing
//! choice has no agent property (supersampling is the render scale), so it is not translated here.
//!
//! The arguments are passed to the game's direct launch as separate arguments, never through a shell, so a jar
//! path with spaces needs no quoting.

use std::io;
use std::path::{Path, PathBuf};

/// The agent's `skgfx.fx.quality` levels, cheapest first.
pub const SHADER_QUALITIES: [&str; 4] = ["low", "medium", "high", "ultra"];

/// Where the agent writes what the player changes in the game's `/mods` window (its `skgfx.live` property).
pub fn live_file(run_dir: &Path) -> PathBuf {
    run_dir.join("graphics.txt")
}

/// What the player changed in the game, in the page's own units.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct GraphicsChanges {
    pub render_scale_percent: Option<u32>,
    pub sharpening_percent: Option<u32>,
    pub sharp_hud: Option<bool>,
    pub shader_effects: Option<bool>,
    pub shader_quality: Option<u32>,
    pub show_fps: Option<bool>,
}

/// Reads the agent's `skgfx.<name>=<value>` lines. Anything unknown or unreadable is left out.
fn changes(text: &str) -> GraphicsChanges {
    let mut c = GraphicsChanges::default();
    for (name, value) in text.lines().filter_map(|l| l.trim().strip_prefix("skgfx.")?.split_once('=')) {
        let percent =
            || value.parse::<f32>().ok().filter(|v| (0.0..=4.0).contains(v)).map(|v| (v * 100.0).round() as u32);
        let on = || value.parse::<bool>().ok();
        match name {
            "scale" => c.render_scale_percent = percent(),
            "sharpen" => c.sharpening_percent = percent(),
            "hudsplit" => c.sharp_hud = on(),
            "fx" => c.shader_effects = on(),
            "fx.quality" => c.shader_quality = SHADER_QUALITIES.iter().position(|q| *q == value).map(|i| i as u32),
            "counter" => c.show_fps = on(),
            _ => {}
        }
    }
    c
}

/// Takes what the player changed in the game over, once: the file is gone afterwards. `None` without one.
pub fn take_changes(run_dir: &Path) -> io::Result<Option<GraphicsChanges>> {
    let path = live_file(run_dir);
    let bytes = match crate::bounded::read_regular(&path, 64 * 1024) {
        Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(None),
        other => other?,
    };
    std::fs::remove_file(path)?;
    Ok(Some(changes(&String::from_utf8_lossy(&bytes))))
}

/// The Graphics page's values, in the page's own units.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct GraphicsSettings {
    /// Render scale in percent (the agent takes 0.25 to 4.0).
    pub render_scale_percent: u32,
    /// Sharpening strength in percent (the agent takes 0 to 1).
    pub sharpening_percent: u32,
    /// Draw the HUD in its own full-resolution layer.
    pub sharp_hud: bool,
    /// Post-processing of the 3D scene (ambient occlusion, bloom, colour grading): the agent's `skgfx.fx` switch.
    pub shader_effects: bool,
    /// How much the shader effects do: an index into [`SHADER_QUALITIES`].
    pub shader_quality: u32,
    /// Show the agent's FPS counter (it is on by default in the agent, so only "off" is sent).
    pub show_fps: bool,
    /// Frame generation (experimental, adaptive mode).
    pub frame_generation: bool,
    /// The frame rate frame generation aims for; 0 means the screen's refresh rate.
    pub target_fps: u32,
}

/// A percentage as the agent's decimal: 150 -> `1.5`, 100 -> `1`.
fn fraction(percent: u32) -> String {
    let whole = percent / 100;
    let rest = percent % 100;
    match (rest, rest % 10) {
        (0, _) => whole.to_string(),
        (_, 0) => format!("{whole}.{}", rest / 10),
        _ => format!("{whole}.{rest:02}"),
    }
}

/// `-javaagent:<jar>` followed by the properties. Values are clamped to the agent's ranges, so a hand-edited
/// settings file cannot make the agent refuse to start. `live` lets the game's `/mods` window change them (an agent that
/// does not know it ignores it).
pub fn agent_args(agent_jar: &Path, settings: &GraphicsSettings, live: Option<&Path>) -> Vec<String> {
    let mut args = vec![format!("-javaagent:{}", agent_jar.display())];
    args.push(format!("-Dskgfx.scale={}", fraction(settings.render_scale_percent.clamp(25, 400))));
    args.push(format!("-Dskgfx.sharpen={}", fraction(settings.sharpening_percent.min(100))));
    if settings.sharp_hud {
        args.push("-Dskgfx.hudsplit=true".to_owned());
    }
    if settings.shader_effects {
        args.push("-Dskgfx.fx=true".to_owned());
    }
    // Also while the effects are off, when the game can switch them on.
    if settings.shader_effects || live.is_some() {
        let quality = SHADER_QUALITIES[(settings.shader_quality as usize).min(SHADER_QUALITIES.len() - 1)];
        args.push(format!("-Dskgfx.fx.quality={quality}"));
    }
    if !settings.show_fps {
        args.push("-Dskgfx.counter=false".to_owned());
    }
    if settings.frame_generation {
        args.push("-Dskgfx.fg=true".to_owned());
        args.push(format!("-Dskgfx.fg.target={}", settings.target_fps.min(1000)));
    }
    if let Some(file) = live {
        args.push(format!("-Dskgfx.live={}", file.display()));
    }
    args
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::path::PathBuf;

    fn plain() -> GraphicsSettings {
        GraphicsSettings {
            render_scale_percent: 100,
            sharpening_percent: 0,
            sharp_hud: false,
            shader_effects: false,
            shader_quality: 2,
            show_fps: true,
            frame_generation: false,
            target_fps: 120,
        }
    }

    #[test]
    fn percentages_become_the_agents_decimals() {
        for (percent, text) in [(0, "0"), (5, "0.05"), (40, "0.4"), (100, "1"), (125, "1.25"), (150, "1.5"), (200, "2")]
        {
            assert_eq!(fraction(percent), text, "{percent}");
        }
    }

    #[test]
    fn the_basic_arguments() {
        let args = agent_args(&PathBuf::from("/opt/skgfx/skgfx-agent.jar"), &plain(), None);
        assert_eq!(args, ["-javaagent:/opt/skgfx/skgfx-agent.jar", "-Dskgfx.scale=1", "-Dskgfx.sharpen=0"]);
    }

    #[test]
    fn switches_add_their_properties_and_a_path_with_spaces_stays_one_argument() {
        let settings = GraphicsSettings {
            render_scale_percent: 150,
            sharpening_percent: 40,
            sharp_hud: true,
            shader_effects: true,
            shader_quality: 3,
            show_fps: false,
            frame_generation: true,
            target_fps: 144,
        };
        let args = agent_args(&PathBuf::from("/Users/a b/skgfx agent.jar"), &settings, None);
        assert_eq!(args[0], "-javaagent:/Users/a b/skgfx agent.jar");
        for wanted in [
            "-Dskgfx.scale=1.5",
            "-Dskgfx.sharpen=0.4",
            "-Dskgfx.hudsplit=true",
            "-Dskgfx.fx=true",
            "-Dskgfx.fx.quality=ultra",
            "-Dskgfx.counter=false",
            "-Dskgfx.fg=true",
            "-Dskgfx.fg.target=144",
        ] {
            assert!(args.contains(&wanted.to_owned()), "{wanted} in {args:?}");
        }
    }

    #[test]
    fn changes_made_in_the_game_are_taken_over_once() {
        let dir = tempfile::tempdir().unwrap();
        assert_eq!(take_changes(dir.path()).unwrap(), None);
        let file = live_file(dir.path());
        assert!(
            agent_args(Path::new("a.jar"), &plain(), Some(&file)).contains(&format!("-Dskgfx.live={}", file.display()))
        );
        std::fs::write(
            &file,
            "skgfx.scale=1.1\nskgfx.sharpen=0.35\nskgfx.hudsplit=true\nskgfx.fx=maybe\nskgfx.fx.quality=low\nskgfx.fg=true\nx\n",
        )
        .unwrap();
        let want = GraphicsChanges {
            render_scale_percent: Some(110),
            sharpening_percent: Some(35),
            sharp_hud: Some(true),
            shader_quality: Some(0),
            ..GraphicsChanges::default()
        };
        assert_eq!(take_changes(dir.path()).unwrap(), Some(want));
        assert_eq!(take_changes(dir.path()).unwrap(), None);
        assert_eq!(changes("skgfx.scale=NaN\nskgfx.sharpen=-1\nskgfx.fx.quality=best"), GraphicsChanges::default());
    }

    #[test]
    fn out_of_range_values_are_clamped() {
        let settings = GraphicsSettings {
            render_scale_percent: 5000,
            sharpening_percent: 900,
            sharp_hud: false,
            shader_effects: false,
            shader_quality: 2,
            show_fps: true,
            frame_generation: true,
            target_fps: 99_999,
        };
        let args = agent_args(Path::new("a.jar"), &settings, None);
        assert!(args.contains(&"-Dskgfx.scale=4".to_owned()));
        assert!(args.contains(&"-Dskgfx.sharpen=1".to_owned()));
        assert!(args.contains(&"-Dskgfx.fg.target=1000".to_owned()));
        let shaders = GraphicsSettings { shader_effects: true, shader_quality: 9, ..plain() };
        assert!(agent_args(Path::new("a.jar"), &shaders, None).contains(&"-Dskgfx.fx.quality=ultra".to_owned()));
        let tiny = GraphicsSettings { render_scale_percent: 1, ..plain() };
        assert!(agent_args(Path::new("a.jar"), &tiny, None).contains(&"-Dskgfx.scale=0.25".to_owned()));
    }
}
