//! The six colours that stand for a picture, for the launch card's moving backdrop.
//!
//! The backdrop gives every colour the same area, so what matters is that the colours differ, not how much of the picture
//! each covers: a small vivid accent counts as much as the sky. The result is computed once per picture and kept in a
//! small text file beside it, tied to the picture's content.

use std::path::{Path, PathBuf};

use crate::jar::write_atomic;
use crate::net::sha256_hex;

pub const COLORS: usize = 6;
pub type Rgb = [u8; 3];
pub type Palette = [Rgb; COLORS];

/// The extension of the file beside a picture that keeps its colours.
pub const CACHE_EXTENSION: &str = "colors";
/// Part of the cache file: raise it when the colours are chosen differently.
const VERSION: &str = "1";
/// Colours that cover less than this share of the picture are noise (compression, thin outlines).
const MIN_SHARE: f64 = 0.003;

type Lab = [f64; 3];

struct Bin {
    lab: Lab,
    count: f64,
}

fn to_lab(rgb: [f64; 3]) -> Lab {
    let [r, g, b] = rgb.map(|c| {
        let c = c / 255.0;
        if c <= 0.04045 {
            c / 12.92
        } else {
            ((c + 0.055) / 1.055).powf(2.4)
        }
    });
    let l = (0.412_221_470_8 * r + 0.536_332_536_3 * g + 0.051_445_994_7 * b).cbrt();
    let m = (0.211_903_498_2 * r + 0.680_699_545_1 * g + 0.107_396_956_6 * b).cbrt();
    let s = (0.088_302_461_9 * r + 0.281_718_837_6 * g + 0.629_978_700_5 * b).cbrt();
    [
        0.210_454_255_3 * l + 0.793_617_785_0 * m - 0.004_072_046_8 * s,
        1.977_998_495_1 * l - 2.428_592_205_0 * m + 0.450_593_709_9 * s,
        0.025_904_037_1 * l + 0.782_771_766_2 * m - 0.808_675_766_0 * s,
    ]
}

fn to_rgb([l, a, b]: Lab) -> Rgb {
    let x = (l + 0.396_337_777_4 * a + 0.215_803_757_3 * b).powi(3);
    let y = (l - 0.105_561_345_8 * a - 0.063_854_172_8 * b).powi(3);
    let z = (l - 0.089_484_177_5 * a - 1.291_485_548_0 * b).powi(3);
    [
        4.076_741_662_1 * x - 3.307_711_591_3 * y + 0.230_969_929_2 * z,
        -1.268_438_004_6 * x + 2.609_757_401_1 * y - 0.341_319_396_5 * z,
        -0.004_196_086_3 * x - 0.703_418_614_7 * y + 1.707_614_701_0 * z,
    ]
    .map(|c| {
        let c = if c <= 0.003_130_8 { c * 12.92 } else { 1.055 * c.powf(1.0 / 2.4) - 0.055 };
        (c.clamp(0.0, 1.0) * 255.0).round() as u8
    })
}

/// Squared distance; hue and chroma count for more than lightness.
fn distance(p: &Lab, q: &Lab) -> f64 {
    let (l, a, b) = ((p[0] - q[0]) * 0.6, p[1] - q[1], p[2] - q[2]);
    l * l + a * a + b * b
}

fn nearest(lab: &Lab, centres: &[Lab]) -> usize {
    (0..centres.len()).min_by(|&i, &j| distance(lab, &centres[i]).total_cmp(&distance(lab, &centres[j]))).unwrap_or(0)
}

/// The picture's pixels as coarse bins, the ones too small to matter left out (unless that leaves too few colours).
fn bins(pixels: &[u8]) -> Vec<Bin> {
    let mut sums = std::collections::BTreeMap::<u16, ([f64; 3], f64)>::new();
    for p in pixels.chunks_exact(3) {
        let key = (u16::from(p[0] >> 4) << 8) | (u16::from(p[1] >> 4) << 4) | u16::from(p[2] >> 4);
        let (sum, count) = sums.entry(key).or_default();
        for (total, value) in sum.iter_mut().zip(p) {
            *total += f64::from(*value);
        }
        *count += 1.0;
    }
    let least = (pixels.len() / 3) as f64 * MIN_SHARE;
    let enough = sums.values().filter(|(_, count)| *count >= least).count() >= COLORS;
    sums.into_values()
        .filter(|(_, count)| !enough || *count >= least)
        .map(|(sum, count)| Bin { lab: to_lab(sum.map(|s| s / count)), count })
        .collect()
}

/// The colours in the order of the shortest closed tour through them, from the darkest on: neighbours blend without
/// passing through mud, and two pictures' palettes pair up when one changes into the other.
fn tour(colors: &[Lab; COLORS]) -> [Lab; COLORS] {
    fn walk(colors: &[Lab; COLORS], path: &mut Vec<usize>, length: f64, best: &mut (f64, Vec<usize>)) {
        let last = path[path.len() - 1];
        if path.len() == COLORS {
            let total = length + distance(&colors[last], &colors[path[0]]).sqrt();
            // Every tour exists in both directions: the one whose second colour is the darker neighbour is taken.
            if colors[path[1]][0] <= colors[last][0] && total < best.0 - 1e-9 {
                *best = (total, path.clone());
            }
            return;
        }
        for next in 0..COLORS {
            if !path.contains(&next) {
                path.push(next);
                walk(colors, path, length + distance(&colors[last], &colors[next]).sqrt(), best);
                path.pop();
            }
        }
    }
    let darkest = (0..COLORS).min_by(|&i, &j| colors[i][0].total_cmp(&colors[j][0])).unwrap_or(0);
    let mut best = (f64::INFINITY, (0..COLORS).collect());
    walk(colors, &mut vec![darkest], 0.0, &mut best);
    std::array::from_fn(|i| colors[best.1[i]])
}

/// The colours of a picture given as packed 8-bit RGB (a small version is enough). `None` for no pixels.
pub fn palette(pixels: &[u8]) -> Option<Palette> {
    let bins = bins(pixels);
    let first = bins.iter().max_by(|a, b| a.count.total_cmp(&b.count))?;
    // Start from colours far from each other; how common one is only breaks near-ties.
    let mut centres = vec![first.lab];
    let mut different = COLORS;
    while centres.len() < COLORS {
        let gain = |bin: &Bin| distance(&bin.lab, &centres[nearest(&bin.lab, &centres)]) * bin.count.powf(0.3);
        let next = bins.iter().max_by(|a, b| gain(a).total_cmp(&gain(b)))?;
        if gain(next) > 1e-6 {
            centres.push(next.lab);
        } else {
            // Fewer different colours than places: the ones there are take turns.
            different = different.min(centres.len());
            centres.push(centres[centres.len() % different]);
        }
    }
    for _ in 0..6 {
        let mut sums = [([0.0; 3], 0.0); COLORS];
        for bin in &bins {
            let (sum, count) = &mut sums[nearest(&bin.lab, &centres)];
            for (total, value) in sum.iter_mut().zip(bin.lab) {
                *total += value * bin.count;
            }
            *count += bin.count;
        }
        for (centre, (sum, count)) in centres.iter_mut().zip(sums) {
            if count > 0.0 {
                *centre = sum.map(|s| s / count);
            }
        }
    }
    let centres: [Lab; COLORS] = centres.try_into().ok()?;
    Some(tour(&centres).map(to_rgb))
}

pub fn hex(color: Rgb) -> String {
    format!("#{:02x}{:02x}{:02x}", color[0], color[1], color[2])
}

fn parse_hex(text: &str) -> Option<Rgb> {
    let digits = text.strip_prefix('#').filter(|d| d.len() == 6 && d.is_ascii())?;
    let part = |i: usize| u8::from_str_radix(&digits[i..i + 2], 16).ok();
    Some([part(0)?, part(2)?, part(4)?])
}

fn cache_path(picture: &Path) -> PathBuf {
    picture.with_extension(CACHE_EXTENSION)
}

/// The colours of the picture file `picture`, from the file beside it when that belongs to this very picture, else
/// computed from what `decode` makes of its bytes (packed RGB) and saved there.
pub fn cached(picture: &Path, max_bytes: u64, decode: &dyn Fn(&[u8]) -> Vec<u8>) -> Option<Palette> {
    let bytes = crate::bounded::read_regular(picture, max_bytes).ok()?;
    let head = format!("{VERSION} {}", sha256_hex(&bytes));
    let file = cache_path(picture);
    let saved = crate::bounded::read_regular(&file, 1024).ok().and_then(|b| String::from_utf8(b).ok());
    if let Some(colors) = saved.as_deref().and_then(|s| s.strip_prefix(&head)) {
        let colors: Vec<Rgb> = colors.split_whitespace().filter_map(parse_hex).collect();
        if let Ok(palette) = Palette::try_from(colors) {
            return Some(palette);
        }
    }
    let palette = palette(&decode(&bytes))?;
    let _ = write_atomic(&file, format!("{head} {}\n", palette.map(hex).join(" ")).as_bytes());
    Some(palette)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn picture(parts: &[(Rgb, usize)]) -> Vec<u8> {
        parts.iter().flat_map(|(color, n)| color.repeat(*n)).collect()
    }

    fn close(a: Rgb, b: Rgb) -> bool {
        a.iter().zip(b).all(|(x, y)| x.abs_diff(y) <= 3)
    }

    #[test]
    fn a_small_accent_counts_as_much_as_the_background() {
        let parts = [
            ([20, 30, 90], 5000),
            ([240, 240, 235], 900),
            ([230, 60, 40], 60),
            ([250, 200, 40], 60),
            ([40, 160, 90], 60),
            ([120, 70, 170], 60),
        ];
        let found = palette(&picture(&parts)).unwrap();
        for (color, _) in parts {
            assert!(found.iter().any(|f| close(*f, color)), "{color:?} is missing from {found:?}");
        }
    }

    #[test]
    fn a_stray_pixel_is_not_a_colour_of_the_picture() {
        let mut parts: Vec<(Rgb, usize)> = (0..6).map(|i| ([10, 20 + i * 20, 200 - i * 20], 1000)).collect();
        parts.push(([255, 0, 0], 3));
        let found = palette(&picture(&parts)).unwrap();
        assert!(found.iter().all(|c| c[0] < 60), "{found:?}");
    }

    #[test]
    fn one_colour_and_two_colours_still_fill_every_place() {
        assert_eq!(palette(&picture(&[([10, 200, 90], 64)])).unwrap(), [[10, 200, 90]; COLORS]);
        let two = palette(&picture(&[([10, 10, 10], 64), ([240, 240, 240], 64)])).unwrap();
        for color in [[10, 10, 10], [240, 240, 240]] {
            assert_eq!(two.iter().filter(|c| close(**c, color)).count(), COLORS / 2, "{two:?}");
        }
        assert_eq!(palette(&[]), None);
    }

    #[test]
    fn the_order_starts_at_the_darkest_and_does_not_depend_on_where_the_colours_are() {
        let mut parts = [
            ([200, 60, 60], 400),
            ([20, 20, 40], 400),
            ([60, 200, 90], 400),
            ([60, 90, 210], 400),
            ([230, 220, 90], 400),
            ([150, 60, 180], 400),
        ];
        let one = palette(&picture(&parts)).unwrap();
        parts.reverse();
        assert_eq!(one, palette(&picture(&parts)).unwrap());
        assert!(close(one[0], [20, 20, 40]), "{one:?}");
    }

    #[test]
    fn colours_are_computed_once_and_again_only_for_another_picture() {
        let dir = tempfile::tempdir().unwrap();
        let file = dir.path().join("banner.png");
        std::fs::write(&file, b"one").unwrap();
        let runs = std::cell::Cell::new(0);
        let decode = |bytes: &[u8]| {
            runs.set(runs.get() + 1);
            if bytes == b"one" {
                picture(&[([10, 20, 30], 9)])
            } else {
                picture(&[([200, 20, 30], 9)])
            }
        };
        let one = cached(&file, 100, &decode).unwrap();
        assert_eq!((cached(&file, 100, &decode).unwrap(), runs.get()), (one, 1));
        // The same address can bring another picture later: same file name, other content.
        std::fs::write(&file, b"two").unwrap();
        assert_ne!(cached(&file, 100, &decode).unwrap(), one);
        assert_eq!(runs.get(), 2);
        std::fs::write(cache_path(&file), "1 broken").unwrap();
        cached(&file, 100, &decode).unwrap();
        assert_eq!(runs.get(), 3);
        // A picture that cannot be read has no colours, and nothing is saved for it.
        std::fs::write(&file, b"three").unwrap();
        assert_eq!(cached(&file, 100, &|_| Vec::new()), None);
    }
}
