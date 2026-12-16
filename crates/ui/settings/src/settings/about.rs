use app_base::version::{BuildNote, build_date, build_name, build_notes};
use gpui_kit::component::{h_flex, v_flex};
use gpui_kit::prelude::FluentBuilder as _;
use gpui_kit::*;

use crate::i18n::tr;
use crate::views::settings_rows::{ROW_INSET, caption, control_row, row, text_button};
use app_ui_kit::theme;
use crate::{format, updater};

const NOTES_INTRO: &str = "settings.about.custom_build_intro";

pub fn render() -> Div {
    render_with(build_notes(), build_name(), build_date())
}

fn render_with(notes: &[BuildNote], name: Option<&str>, date: Option<&str>) -> Div {
    let build_id = updater::running_version();
    let copied = copy_text(build_id, notes, name, date);
    v_flex()
        .w_full()
        .child(caption("RUSTY TEAMS"))
        .child(control_row(
            tr("settings.help.version"),
            format::short_version(build_id, app_base::version::running_release()),
            div(),
        ))
        .child(control_row(
            tr("settings.about.build"),
            build_id.to_owned(),
            text_button("settings-copy-build", tr("common.copy")).on_click(move |_, _, cx| {
                cx.write_to_clipboard(ClipboardItem::new_string(copied.clone()))
            }),
        ))
        .when(!notes.is_empty(), |page| {
            page.child(caption(tr("settings.caption.custom_build")))
                .when_some(name, |page, name| {
                    page.child(control_row(
                        tr("settings.about.custom_build_name"),
                        name.to_owned(),
                        div(),
                    ))
                })
                .when_some(date, |page, date| {
                    page.child(control_row(
                        tr("settings.about.built"),
                        date.to_owned(),
                        div(),
                    ))
                })
                .child(
                    row().child(
                        div()
                            .text_size(px(13.))
                            .text_color(theme::text_muted())
                            .child(tr(NOTES_INTRO)),
                    ),
                )
                .children(
                    notes
                        .iter()
                        .enumerate()
                        .map(|(index, note)| note_row(index, note)),
                )
        })
}

fn note_row(index: usize, note: &BuildNote) -> Div {
    let title = div()
        .text_size(px(14.))
        .line_height(px(20.))
        .min_w(px(0.))
        .child(note.title.clone());
    let entry = match &note.url {
        Some(url) => {
            let url = url.clone();
            title
                .id(("settings-build-note", index))
                .cursor_pointer()
                .text_color(theme::accent())
                .underline()
                .on_click(move |_, _, cx| app_base::open_link::open_url(cx, &url))
                .into_any_element()
        }
        None => title.text_color(theme::text()).into_any_element(),
    };
    h_flex()
        .w_full()
        .px(px(ROW_INSET))
        .py(px(4.))
        .gap(px(8.))
        .items_start()
        .child(div().text_color(theme::text_muted()).child("•"))
        .child(entry)
}

/// What the Copy button puts on the clipboard: the build id, then the custom build if any: its name,
/// when it was built and its changes.
fn copy_text(
    build_id: &str,
    notes: &[BuildNote],
    name: Option<&str>,
    date: Option<&str>,
) -> String {
    let mut text = build_id.to_owned();
    if !notes.is_empty() {
        text.push_str("\n\nCustom build:");
        if let Some(name) = name {
            text.push_str(&format!(" {name}"));
        }
        if let Some(date) = date {
            text.push_str(&format!("\nBuilt: {date}"));
        }
        for note in notes {
            match &note.url {
                Some(url) => text.push_str(&format!("\n- {} ({url})", note.title)),
                None => text.push_str(&format!("\n- {}", note.title)),
            }
        }
    }
    text
}

#[cfg(test)]
mod tests {
    use super::copy_text;
    use app_base::version::BuildNote;

    fn note(title: &str, url: Option<&str>) -> BuildNote {
        BuildNote {
            title: title.to_owned(),
            url: url.map(str::to_owned),
        }
    }

    #[test]
    fn copy_text_of_an_official_build_is_the_build_id_alone() {
        assert_eq!(copy_text("abc-2026", &[], None, None), "abc-2026");
    }

    #[test]
    fn copy_text_lists_the_custom_changes_with_their_links() {
        let notes = [
            note("Links open in the app", Some("https://x.example/1")),
            note("Plain", None),
        ];
        assert_eq!(
            copy_text("abc-2026", &notes, None, None),
            "abc-2026\n\nCustom build:\n- Links open in the app (https://x.example/1)\n- Plain"
        );
    }

    #[test]
    fn copy_text_names_the_custom_build_and_when_it_was_built() {
        let notes = [note("Plain", None)];
        assert_eq!(
            copy_text(
                "abc-2026",
                &notes,
                Some("local-20261216-abc1234"),
                Some("2026-12-16 14:51 UTC")
            ),
            "abc-2026\n\nCustom build: local-20261216-abc1234\nBuilt: 2026-12-16 14:51 UTC\n- Plain"
        );
    }

    #[test]
    fn copy_text_of_an_official_build_leaves_out_the_build_date() {
        assert_eq!(
            copy_text("abc-2026", &[], None, Some("2026-12-16 14:51 UTC")),
            "abc-2026"
        );
    }
}
