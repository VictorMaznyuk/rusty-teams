use std::sync::OnceLock;

static BUILD_VERSION: OnceLock<&'static str> = OnceLock::new();

pub fn set_build_version(version: &'static str) {
    let _ = BUILD_VERSION.set(version);
}

pub fn build_version() -> &'static str {
    BUILD_VERSION.get().copied().unwrap_or("unknown")
}

static RELEASE_TAG: OnceLock<&'static str> = OnceLock::new();

pub fn set_release_tag(tag: &'static str) {
    let _ = RELEASE_TAG.set(tag);
}

/// Set only in builds of a `v*` tag, so local and deployed dev builds never pull a GitHub release.
pub fn release_tag() -> Option<&'static str> {
    RELEASE_TAG.get().copied()
}

/// The release this build counts as: its tag in CI builds (a nightly included), the
/// workspace version (kept equal to the latest release) in a local build.
pub fn running_release() -> &'static str {
    release_tag().unwrap_or(concat!("v", env!("CARGO_PKG_VERSION")))
}

/// The licenses of the third-party code in this release, which every release carries as a file.
pub fn third_party_notice_url() -> String {
    let tag = running_release();
    let version = tag.trim_start_matches('v');
    format!(
        "https://github.com/danieldaeschle/rusty-teams/releases/download/{tag}/rusty-teams-{version}-THIRD_PARTY_LICENSES.txt"
    )
}

/// One change a custom build (a fork, a distro package) adds to the official release.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct BuildNote {
    pub title: String,
    pub url: Option<String>,
}

const MAX_BUILD_NOTES: usize = 20;
const MAX_NOTE_TITLE_CHARS: usize = 120;

/// Parses `TEAMS_BUILD_NOTES`: one change per line, `<title> | <url>`.
pub fn parse_build_notes(text: &str) -> Vec<BuildNote> {
    text.lines()
        .map(str::trim)
        .filter(|line| !line.is_empty() && !line.starts_with('#'))
        .filter_map(|line| {
            // The last `|` splits, so a title may contain `|`; an address must not (write it as %7C).
            let (title, url) = match line.rsplit_once('|') {
                Some((title, url)) => (title.trim(), url.trim()),
                None if line.starts_with("https://") && !line.contains(' ') => ("", line),
                None => (line, ""),
            };
            // A line that is only an address shows the address and links it.
            let title = if title.is_empty() { url } else { title };
            if title.is_empty() {
                return None;
            }
            Some(BuildNote {
                title: truncate_title(title),
                url: url
                    .starts_with("https://")
                    .then(|| url.to_owned())
                    .filter(|url| url.len() > "https://".len()),
            })
        })
        .take(MAX_BUILD_NOTES)
        .collect()
}

fn truncate_title(title: &str) -> String {
    if title.chars().count() <= MAX_NOTE_TITLE_CHARS {
        return title.to_owned();
    }
    let kept: String = title.chars().take(MAX_NOTE_TITLE_CHARS - 1).collect();
    format!("{}…", kept.trim_end())
}

static BUILD_NOTES: OnceLock<Vec<BuildNote>> = OnceLock::new();

pub fn set_build_notes(notes: Vec<BuildNote>) {
    let _ = BUILD_NOTES.set(notes);
}

pub fn build_notes() -> &'static [BuildNote] {
    BUILD_NOTES.get().map_or(&[], Vec::as_slice)
}

static BUILD_NAME: OnceLock<&'static str> = OnceLock::new();

/// The custom build's own name, from `TEAMS_BUILD_NAME` (empty in official builds).
pub fn set_build_name(name: &'static str) {
    let _ = BUILD_NAME.set(name);
}

pub fn build_name() -> Option<&'static str> {
    BUILD_NAME.get().copied().filter(|name| !name.is_empty())
}

static BUILD_DATE: OnceLock<&'static str> = OnceLock::new();

/// When this binary was built, `YYYY-MM-DD HH:MM UTC`.
pub fn set_build_date(date: &'static str) {
    let _ = BUILD_DATE.set(date);
}

pub fn build_date() -> Option<&'static str> {
    BUILD_DATE.get().copied().filter(|date| !date.is_empty())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn note(title: &str, url: Option<&str>) -> BuildNote {
        BuildNote {
            title: title.to_owned(),
            url: url.map(str::to_owned),
        }
    }

    #[test]
    fn a_line_is_a_title_and_an_https_link() {
        assert_eq!(
            parse_build_notes("Links open in the app | https://example.com/pull/1\nPlain change"),
            vec![
                note("Links open in the app", Some("https://example.com/pull/1")),
                note("Plain change", None),
            ]
        );
    }

    #[test]
    fn blank_lines_and_comments_are_skipped_and_spaces_trimmed() {
        let text =
            "# what this build adds\n\n   \n  Title one   |   https://a.example/x  \r\n  # later\n";
        assert_eq!(
            parse_build_notes(text),
            vec![note("Title one", Some("https://a.example/x"))]
        );
    }

    #[test]
    fn a_link_that_is_not_https_is_dropped_and_the_title_stays() {
        assert_eq!(
            parse_build_notes(
                "A | http://a.example\nB | javascript:alert(1)\nC | file:///etc/passwd\nD | https://"
            ),
            vec![
                note("A", None),
                note("B", None),
                note("C", None),
                note("D", None)
            ]
        );
    }

    #[test]
    fn a_bare_address_is_its_own_title_and_link_and_a_lone_separator_is_skipped() {
        assert_eq!(
            parse_build_notes(" | https://a.example\nhttps://b.example/x\nsee https://c.example"),
            vec![
                note("https://a.example", Some("https://a.example")),
                note("https://b.example/x", Some("https://b.example/x")),
                note("see https://c.example", None),
            ]
        );
        assert!(parse_build_notes("|").is_empty());
        assert_eq!(
            parse_build_notes("a | b | https://x.example"),
            vec![note("a | b", Some("https://x.example"))]
        );
    }

    #[test]
    fn at_most_twenty_notes_are_kept() {
        let text: String = (0..30).map(|n| format!("change {n}\n")).collect();
        let notes = parse_build_notes(&text);
        assert_eq!(notes.len(), 20);
        assert_eq!(notes[19].title, "change 19");
    }

    #[test]
    fn a_long_title_is_cut_to_120_characters_with_an_ellipsis() {
        let notes = parse_build_notes(&"ж".repeat(200));
        assert_eq!(notes[0].title.chars().count(), 120);
        assert!(notes[0].title.ends_with('…'));
        let exact = parse_build_notes(&"x".repeat(120));
        assert_eq!(exact[0].title, "x".repeat(120));
    }

    #[test]
    fn nothing_to_say_gives_no_notes() {
        assert!(parse_build_notes("").is_empty());
        assert!(parse_build_notes("\n# only a comment\n  \n").is_empty());
        assert!(build_notes().is_empty());
    }
}
