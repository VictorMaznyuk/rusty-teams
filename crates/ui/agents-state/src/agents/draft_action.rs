//! Agent actions run on the composer draft through the «Write with» pipeline.

use agents::{
    AgentAction, AgentProfile, AgentSettings, MessageContext, ThreadMessage, build_prompt,
};

pub const DRAFT_SENDER: &str = "Me";

/// The chat profile that runs `action` on a draft: the action's own agent when it is a chat API
/// profile, else the «Write with» profile. `None` means Teams Copilot. Command agents (Claude Code,
/// Codex, Copilot CLI) are never used here: they run as processes, not as one chat request.
pub fn draft_writer<'a>(
    settings: &'a AgentSettings,
    action: &AgentAction,
) -> Option<&'a AgentProfile> {
    settings
        .agents
        .iter()
        .find(|agent| agent.id == action.agent_id && agent.is_chat())
        .or_else(|| settings.write_with_profile())
}

/// The action's prompt with the draft as `{message}` and the newest chat messages as `{thread}`.
/// A draft has no message id and no session, so those placeholders render empty.
pub fn draft_prompt(
    action: &AgentAction,
    chat: &str,
    conversation_id: &str,
    draft: &str,
    thread: Vec<ThreadMessage>,
) -> String {
    let context = MessageContext {
        sender: DRAFT_SENDER.to_owned(),
        chat: chat.to_owned(),
        conversation_id: conversation_id.to_owned(),
        message_id: String::new(),
        message: draft.to_owned(),
        thread,
    };
    build_prompt(action, &context, "", "", &action.agent_id)
}

#[cfg(test)]
mod tests {
    use agents::AgentBackend;

    use super::*;

    fn chat_profile(id: &str) -> AgentProfile {
        AgentProfile {
            id: id.to_owned(),
            name: format!("{id} chat"),
            backend: AgentBackend::Anthropic {
                model: "model".to_owned(),
                api_key: String::new(),
            },
            ..AgentProfile::default()
        }
    }

    fn settings(write_with: &str) -> AgentSettings {
        AgentSettings {
            agents: vec![
                AgentProfile::claude_wsl(),
                chat_profile("helper"),
                chat_profile("writer"),
            ],
            write_with: write_with.to_owned(),
            ..AgentSettings::default()
        }
    }

    fn action_on(agent_id: &str, template: &str) -> AgentAction {
        AgentAction {
            id: "act".to_owned(),
            label: "Act".to_owned(),
            agent_id: agent_id.to_owned(),
            prompt_template: template.to_owned(),
            ..AgentAction::default()
        }
    }

    #[test]
    fn a_chat_agent_runs_its_own_action() {
        let settings = settings("writer");
        let writer = draft_writer(&settings, &action_on("helper", "{message}"));
        assert_eq!(writer.map(|profile| profile.id.as_str()), Some("helper"));
    }

    #[test]
    fn a_command_agent_hands_the_draft_to_write_with() {
        let settings = settings("writer");
        let writer = draft_writer(&settings, &action_on("claude", "{message}"));
        assert_eq!(writer.map(|profile| profile.id.as_str()), Some("writer"));
    }

    #[test]
    fn a_command_agent_without_write_with_falls_back_to_copilot() {
        let settings = settings("");
        assert!(draft_writer(&settings, &action_on("claude", "{message}")).is_none());
    }

    #[test]
    fn the_prompt_carries_the_draft_and_the_recent_messages() {
        let thread = vec![ThreadMessage {
            sender: "Anna".to_owned(),
            text: "Can you send the report?".to_owned(),
            time: "2026-12-09 10:00".to_owned(),
        }];
        let prompt = draft_prompt(
            &action_on(
                "helper",
                "From {sender} in {chat}: {message}\n{thread}\nid=[{message_id}]",
            ),
            "Project",
            "19:chat",
            "hello draft",
            thread,
        );
        assert!(
            prompt.contains("From Me in Project: hello draft"),
            "{prompt}"
        );
        assert!(
            prompt.contains("Anna (2026-12-09 10:00): Can you send the report?"),
            "{prompt}"
        );
        assert!(prompt.contains("id=[]"), "{prompt}");
    }
}
