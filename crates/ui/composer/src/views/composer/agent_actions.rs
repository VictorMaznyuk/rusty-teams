//! The robot button of the composer: the agent actions of the message toolbar, run on the draft.

use std::rc::Rc;

use gpui_kit::assets::IconName;
use gpui_kit::component::button::{Button, ButtonVariants as _};
use gpui_kit::component::menu::DropdownMenu as _;
use gpui_kit::*;

use super::rewrite::COPILOT_NAME;
use super::{COMPOSER_BUTTON_SIZE, COMPOSER_ICON_SIZE, Composer};
use crate::theme;
use crate::views::message_actions::{Action, DelegateEntry, delegate_entries};
use crate::views::widgets::icon;

pub const AGENT_ACTIONS_BUTTON_TAG: &str = "composer/actions/agents";
const BUTTON_LABEL: &str = "Agent actions";

impl Composer {
    pub(super) fn render_agent_actions_button(
        &self,
        cx: &mut Context<Self>,
    ) -> Option<Stateful<Div>> {
        if !self.rewrite_button_fits() || !self.rewrite_available(cx) {
            return None;
        }
        let settings = crate::agents::runs_handle(cx)?.read(cx).settings().clone();
        if settings.actions.is_empty() {
            return None;
        }
        let composer = cx.entity().downgrade();
        let entries: Vec<DelegateEntry> = settings
            .actions
            .iter()
            .map(|action| {
                let agent_name = crate::agents::draft_action::draft_writer(&settings, action)
                    .map(|profile| profile.name.clone())
                    .unwrap_or_else(|| COPILOT_NAME.to_owned());
                let (composer, action_id) = (composer.clone(), action.id.clone());
                DelegateEntry {
                    label: action.label.clone(),
                    agent_name,
                    action: Rc::new(move |_, cx| {
                        composer
                            .update(cx, |this, cx| this.request_agent_action(&action_id, cx))
                            .ok();
                    }),
                }
            })
            .collect();
        let manage: Action = Rc::new(|_, cx| crate::agents::open_settings(cx));
        Some(
            div()
                .id(AGENT_ACTIONS_BUTTON_TAG)
                .debug_selector(|| AGENT_ACTIONS_BUTTON_TAG.into())
                .child(
                    Button::new("composer-agent-actions")
                        .child(icon(IconName::Bot, COMPOSER_ICON_SIZE, theme::text_muted()))
                        .ghost()
                        .size(px(COMPOSER_BUTTON_SIZE))
                        .tooltip(BUTTON_LABEL)
                        .dropdown_menu_with_anchor(Anchor::BottomRight, move |popup, _, _| {
                            delegate_entries(popup, &entries, Some(manage.clone()))
                        }),
                ),
        )
    }
}
