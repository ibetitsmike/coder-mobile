// Coder Agents (chats, projects, models, MCP) wire types
// Verbatim subset of site/src/api/typesGenerated.ts at coder/coder commit 5f61a045ab6c50b93603b520fea62f2911ac232a.
// Generated from the Go SDK (codersdk) by 'guts'. Do not edit: regenerate with
// tools/extract_types.py when the pinned commit changes.
// 270 declarations blocks; seeds: 245.

// From codersdk/users.go
export type AgentChatSendShortcut = "enter" | "modifier_enter";

export const AgentChatSendShortcuts: AgentChatSendShortcut[] = [
	"enter",
	"modifier_enter",
];

// From codersdk/users.go
export type AgentDisplayMode = "always_collapsed" | "always_expanded" | "auto";

export const AgentDisplayModes: AgentDisplayMode[] = [
	"always_collapsed",
	"always_expanded",
	"auto",
];

// From agenthooks/types.go
/**
 * ChatRef identifies the chat a lifecycle hook event refers to.
 */
export interface AgentHookChatRef {
	readonly chat_id: string;
	readonly owner_id: string;
	readonly workspace_id?: string;
	readonly turn_id?: string;
	readonly parent_chat_id?: string;
	/**
	 * RootChatID identifies the user-facing root of the chat tree.
	 */
	readonly root_chat_id?: string;
}

// From codersdk/workspaceagents.go
export type AgentSubsystem = "envbox" | "envbuilder" | "exectrace";

export const AgentSubsystems: AgentSubsystem[] = [
	"envbox",
	"envbuilder",
	"exectrace",
];

// From codersdk/workspaces.go
export type AutomaticUpdates = "always" | "never";

export const AutomaticUpdateses: AutomaticUpdates[] = ["always", "never"];

// From codersdk/workspacebuilds.go
export type BuildReason =
	| "autodelete"
	| "autostart"
	| "autostop"
	| "cli"
	| "dashboard"
	| "dormancy"
	| "initiator"
	| "jetbrains_connection"
	| "ssh_connection"
	| "vscode_connection";

export const BuildReasons: BuildReason[] = [
	"autodelete",
	"autostart",
	"autostop",
	"cli",
	"dashboard",
	"dormancy",
	"initiator",
	"jetbrains_connection",
	"ssh_connection",
	"vscode_connection",
];

// From codersdk/chats.go
/**
 * ChangedDiffStatus is the diff status of one ref after a change.
 * When the ref has no stored status, Status has only chat_id.
 */
export interface ChangedDiffStatus {
	readonly ref: DiffStatusRef;
	readonly status: ChatDiffStatus | null;
}

// From codersdk/chats.go
/**
 * Chat represents a chat session with an AI agent.
 */
export interface Chat {
	readonly id: string;
	readonly organization_id: string;
	readonly owner_id: string;
	readonly owner_username?: string;
	readonly owner_name?: string;
	readonly workspace_id?: string;
	readonly project_id?: string;
	readonly build_id?: string;
	readonly agent_id?: string;
	readonly parent_chat_id?: string;
	readonly root_chat_id?: string;
	readonly last_model_config_id: string;
	readonly last_reasoning_effort?: string;
	readonly title: string;
	/**
	 * TitleSource is where Title came from. A title write applies only when
	 * the current source ranks the same as or lower than the incoming one,
	 * in the order fallback, generated, user.
	 */
	readonly title_source: ChatTitleSource;
	/**
	 * TitleUpdatedAt orders title changes. Title writes do not change
	 * UpdatedAt.
	 */
	readonly title_updated_at: string;
	readonly status: ChatStatus;
	readonly plan_mode?: ChatPlanMode;
	readonly last_error?: ChatError;
	readonly last_turn_summary: string | null;
	/**
	 * Summary is the persisted whole-chat summary, generated in the background.
	 * It is nil until the first summary has been produced.
	 */
	readonly summary: string | null;
	/**
	 * DiffStatus is the primary pull request. It is the ref with the
	 * most recent git report.
	 */
	readonly diff_status?: ChatDiffStatus;
	/**
	 * DiffStatuses lists every ref the chat tracks. The order is
	 * stable and follows the first report of each ref. DiffStatus
	 * marks the primary.
	 */
	readonly diff_statuses?: readonly ChatDiffStatus[];
	readonly created_at: string;
	readonly updated_at: string;
	readonly archived: boolean;
	/**
	 * Shared is true when this chat's root chat has explicit user or group ACL entries.
	 */
	readonly shared: boolean;
	readonly pin_order: number;
	readonly mcp_server_ids: readonly string[];
	readonly labels: Record<string, string>;
	readonly files?: readonly ChatFileMetadata[];
	/**
	 * HasUnread is true when assistant messages exist beyond
	 * the owner's read cursor, which updates on stream
	 * connect and disconnect and via UpdateChatRequest.Read.
	 */
	readonly has_unread: boolean;
	/**
	 * Context reports the chat's pinned workspace-context state and
	 * whether it has drifted from the agent's latest pushed snapshot.
	 * Nil when the chat has no pinned context yet.
	 */
	readonly context?: ChatContext;
	/**
	 * QueuedForCapacity reports that the chat is waiting for a concurrent
	 * agent slot. Single-chat reads derive it; list responses leave it false.
	 */
	readonly queued_for_capacity?: boolean;
	readonly warnings?: readonly string[];
	readonly client_type: ChatClientType;
	/**
	 * InlineMCPServers lists the inline MCP servers declared on the chat,
	 * without headers. Only the single-chat GET sets it.
	 * Experimental.
	 */
	readonly inline_mcp_servers?: readonly InlineMCPServer[];
	/**
	 * Children holds child (subagent) chats nested under this root
	 * chat. Always initialized to an empty slice so the JSON field
	 * is present as []. Child chats cannot create their own
	 * subagents, so nesting depth is capped at 1 and this slice is
	 * always empty for child chats.
	 */
	readonly children: readonly Chat[];
}

// From codersdk/chats.go
export interface ChatACL {
	readonly users: readonly ChatUser[];
	readonly groups: readonly ChatGroup[];
}

// From codersdk/chats.go
/**
 * ChatACPTranscriptMessage is a workspace-local ACP message returned by
 * acp_wait_agent without database message metadata.
 */
export interface ChatACPTranscriptMessage {
	readonly role: ChatMessageRole;
	readonly content: readonly ChatMessagePart[];
}

// From codersdk/chats.go
/**
 * ChatAttachment is a file part of a chat message, returned by
 * GET /api/v2/chats/{chat}/attachments.
 */
export interface ChatAttachment {
	readonly message_id: number;
	/**
	 * PartIndex is the file part's position in the message content the
	 * messages endpoint returns.
	 */
	readonly part_index: number;
	readonly role: ChatAttachmentRole;
	readonly file: ChatAttachmentFile;
}

// From codersdk/chats.go
/**
 * ChatAttachmentFile holds the fields of a file part, the only part type
 * the attachments endpoint returns.
 */
export interface ChatAttachmentFile {
	readonly type: ChatAttachmentFileType;
	readonly media_type: string;
	readonly name?: string;
	/**
	 * Data holds an inline file's bytes, which JSON carries as a base64 string.
	 */
	readonly data?: string;
	/**
	 * Omitted, not null, for an inline file.
	 */
	readonly file_id?: string;
}

// From codersdk/chats.go
export type ChatAttachmentFileType = "file";

export const ChatAttachmentFileTypes: ChatAttachmentFileType[] = ["file"];

// From codersdk/chats.go
export type ChatAttachmentMediaType =
	| "application/json"
	| "application/pdf"
	| "image/gif"
	| "image/jpeg"
	| "image/png"
	| "image/svg+xml"
	| "image/webp"
	| "text/csv"
	| "text/markdown"
	| "text/plain";

export const ChatAttachmentMediaTypes: ChatAttachmentMediaType[] = [
	"application/json",
	"application/pdf",
	"image/gif",
	"image/jpeg",
	"image/png",
	"image/svg+xml",
	"image/webp",
	"text/csv",
	"text/markdown",
	"text/plain",
];

// From codersdk/chats.go
export type ChatAttachmentRole = "assistant" | "user";

export const ChatAttachmentRoles: ChatAttachmentRole[] = ["assistant", "user"];

// From codersdk/chats.go
/**
 * ChatAttachmentsResponse is the payload of
 * GET /api/v2/chats/{chat}/attachments. Attachments are returned newest
 * first.
 */
export interface ChatAttachmentsResponse {
	readonly attachments: readonly ChatAttachment[];
}

// From codersdk/chats.go
/**
 * ChatAutoArchiveDaysResponse contains the current chat auto-archive setting.
 */
export interface ChatAutoArchiveDaysResponse {
	readonly auto_archive_days: number;
}

// From codersdk/chats.go
export type ChatBusyBehavior = "queue" | "steer";

export const ChatBusyBehaviors: ChatBusyBehavior[] = ["queue", "steer"];

// From codersdk/chats.go
export type ChatClientType = "api" | "ui";

export const ChatClientTypes: ChatClientType[] = ["api", "ui"];

// From codersdk/chats.go
/**
 * ChatCompactionThresholdKeyPrefix scopes per-model chat compaction
 * threshold settings.
 */
export const ChatCompactionThresholdKeyPrefix =
	"chat_compaction_threshold_pct:";

// From codersdk/chats.go
export type ChatComputerUseProvider = "anthropic" | "openai" | "openai-compat";

export const ChatComputerUseProviders: ChatComputerUseProvider[] = [
	"anthropic",
	"openai",
	"openai-compat",
];

// From codersdk/deployment.go
/**
 * ChatConfig configures Coder Agents chats.
 */
export interface ChatConfig {
	readonly acquire_batch_size: number;
	readonly debug_logging_enabled: boolean;
	readonly hook_url: string;
	readonly hook_secret: string;
	readonly hook_timeout: number;
	readonly hook_enabled: boolean;
	readonly hook_allow_insecure: boolean;
	readonly stream_silence_timeout: number;
	/**
	 * MaxStepsPerTurn is the maximum number of steps in a chat turn.
	 */
	readonly max_steps_per_turn: number;
	/**
	 * MaxGenerationRetries is the maximum number of consecutive retries
	 * after a model generation fails with a transient error.
	 */
	readonly max_generation_retries: number;
	/**
	 * MaxQueuedMessagesPerChat is the maximum number of messages that can
	 * be queued in a chat.
	 */
	readonly max_queued_messages_per_chat: number;
	/**
	 * MaxAttachmentsPerChat is the maximum number of files linked to a
	 * chat.
	 */
	readonly max_attachments_per_chat: number;
	/**
	 * MaxPromptBytes is the maximum size in bytes of the deployment system
	 * prompt, the plan mode instructions, and each user's custom prompt.
	 */
	readonly max_prompt_bytes: number;
	/**
	 * MaxConcurrentRecordingUploads is the maximum number of virtual
	 * desktop recordings that each Coder server stores at the same time.
	 */
	readonly max_concurrent_recording_uploads: number;
	/**
	 * @deprecated AI Gateway routing is now the only routing path. Setting this
	 * value has no effect. This option will be removed in a future release.
	 */
	readonly ai_gateway_routing_enabled: boolean;
}

// From codersdk/chats.go
/**
 * ChatContext reports a chat's pinned workspace context and whether it has
 * drifted from the agent's latest pushed snapshot. The chat stays usable
 * when dirty; refreshing re-pins it to the latest snapshot.
 */
export interface ChatContext {
	/**
	 * Dirty is true when the agent's latest snapshot hash differs from the
	 * chat's pinned hash.
	 */
	readonly dirty: boolean;
	/**
	 * DirtySince is when drift was first detected; nil when not dirty.
	 */
	readonly dirty_since?: string;
	/**
	 * Error is the snapshot-level error copied from the pinned snapshot
	 * (empty when healthy).
	 */
	readonly error?: string;
	/**
	 * Resources is the chat's pinned workspace-context inventory,
	 * metadata only (no bodies). It is populated only on the single-chat
	 * GET response; list and watch
	 * payloads leave it nil to stay lightweight.
	 */
	readonly resources?: readonly ChatContextResource[];
}

// From codersdk/chats.go
export interface ChatContextFilePart {
	readonly type: "context-file";
	/**
	 * ContextFilePath is the absolute path of a file loaded into
	 * the LLM context (e.g. an AGENTS.md instruction file).
	 */
	readonly context_file_path: string;
	/**
	 * ContextFileTruncated indicates the file exceeded the 64KiB
	 * instruction file limit and was truncated.
	 */
	readonly context_file_truncated?: boolean;
	/**
	 * ContextFileAgentID is the workspace agent that provided
	 * this context file. Used to detect when the agent changes
	 * (e.g. workspace rebuilt) so instruction files can be
	 * re-persisted with fresh content.
	 */
	readonly context_file_agent_id?: string;
}

// From codersdk/chats.go
/**
 * ChatContextResource is one resource in the chat's pinned workspace-context
 * inventory. It is metadata only; bodies are omitted. Reported
 * only on the single-chat GET response.
 */
export interface ChatContextResource {
	/**
	 * Source is the resource locator: the canonical file path for an
	 * instruction file, the skill directory for a skill, the file path for
	 * an MCP config, the server name for an MCP server, or an ACP harness slug.
	 */
	readonly source: string;
	readonly kind: ChatContextResourceKind;
	/**
	 * SourcePath is the configuration directory for an ACP harness.
	 */
	readonly source_path?: string;
	/**
	 * SizeBytes is the original payload size in bytes.
	 */
	readonly size_bytes: number;
	/**
	 * SkillName and SkillDescription are populated only for skill kinds.
	 */
	readonly skill_name?: string;
	readonly skill_description?: string;
	/**
	 * Tools lists the tools exposed by an MCP server. Populated only for the
	 * mcp_server kind; nil otherwise.
	 */
	readonly tools?: readonly ChatContextTool[];
	/**
	 * Status is the resource's health. Non-ok resources (invalid, unreadable,
	 * oversize, excluded) are still reported so the UI can surface why a
	 * resource was dropped from the prompt instead of silently omitting it;
	 * their body-specific fields (skill name, tools) are empty.
	 */
	readonly status: ChatContextResourceStatus;
	/**
	 * Error explains a non-ok Status; empty when healthy. May also carry a
	 * non-fatal warning when Status is ok.
	 */
	readonly error?: string;
}

// From codersdk/chats.go
export type ChatContextResourceKind =
	| "acp_harness"
	| "instruction_file"
	| "mcp_config"
	| "mcp_server"
	| "skill";

export const ChatContextResourceKinds: ChatContextResourceKind[] = [
	"acp_harness",
	"instruction_file",
	"mcp_config",
	"mcp_server",
	"skill",
];

// From codersdk/chats.go
export type ChatContextResourceStatus =
	| "excluded"
	| "invalid"
	| "ok"
	| "oversize"
	| "unreadable";

export const ChatContextResourceStatuses: ChatContextResourceStatus[] = [
	"excluded",
	"invalid",
	"ok",
	"oversize",
	"unreadable",
];

// From codersdk/chats.go
/**
 * ChatContextTool is one tool exposed by a pinned MCP server, reported on the
 * single-chat GET response. Metadata only; the input schema is omitted.
 */
export interface ChatContextTool {
	/**
	 * Name is the tool name with the `<server>__` prefix the agent adds
	 * stripped, so it reads as the server exposes it.
	 */
	readonly name: string;
	/**
	 * Description is the tool's human-readable summary; may be empty.
	 */
	readonly description?: string;
}

// From codersdk/chats.go
/**
 * ChatCost is the AI Gateway cost for the requested chat's whole tree.
 * Root and subagent chats report the same total.
 * RequestCount counts every finished request in the tree, including ones that
 * recorded no billable usage at all, such as a request that failed upstream.
 * UnpricedRequestCount counts requests with at least one usage record whose
 * model had no recorded price; RequestCount includes them and
 * TotalCostMicros omits only their unpriced usage.
 */
export interface ChatCost {
	readonly chat_id: string;
	readonly total_cost_micros: number;
	readonly request_count: number;
	readonly unpriced_request_count: number;
}

// From codersdk/chats.go
/**
 * ChatDebugLoggingAdminSettings describes the runtime admin setting
 * that allows users to opt into chat debug logging.
 */
export interface ChatDebugLoggingAdminSettings {
	readonly allow_users: boolean;
	readonly forced_by_deployment: boolean;
}

// From codersdk/chats.go
/**
 * ChatDebugRetentionDaysResponse contains the current chat debug run
 * retention setting.
 */
export interface ChatDebugRetentionDaysResponse {
	readonly debug_retention_days: number;
}

// From codersdk/chats.go
/**
 * ChatDebugRun is the detailed run response returned by the run-detail
 * endpoint. It includes the same summary fields as ChatDebugRunSummary
 * along with the full step history for the run.
 */
export interface ChatDebugRun {
	readonly id: string;
	readonly chat_id: string;
	readonly root_chat_id?: string;
	readonly parent_chat_id?: string;
	readonly model_config_id?: string;
	readonly trigger_message_id?: number;
	readonly history_tip_message_id?: number;
	readonly kind: ChatDebugRunKind;
	readonly status: ChatDebugStatus;
	readonly provider?: string;
	readonly model?: string;
	// empty interface{} type, falling back to unknown
	readonly summary: Record<string, unknown>;
	readonly started_at: string;
	readonly updated_at: string;
	readonly finished_at?: string;
	readonly steps: readonly ChatDebugStep[];
}

// From codersdk/chats.go
export type ChatDebugRunKind =
	| "chat_turn"
	| "compaction"
	| "quickgen"
	| "title_generation";

export const ChatDebugRunKinds: ChatDebugRunKind[] = [
	"chat_turn",
	"compaction",
	"quickgen",
	"title_generation",
];

// From codersdk/chats.go
/**
 * ChatDebugRunSummary is a lightweight run entry for list endpoints.
 */
export interface ChatDebugRunSummary {
	readonly id: string;
	readonly chat_id: string;
	readonly kind: ChatDebugRunKind;
	readonly status: ChatDebugStatus;
	readonly provider?: string;
	readonly model?: string;
	// empty interface{} type, falling back to unknown
	readonly summary: Record<string, unknown>;
	readonly started_at: string;
	readonly updated_at: string;
	readonly finished_at?: string;
}

// From codersdk/chats.go
export type ChatDebugStatus =
	| "completed"
	| "error"
	| "in_progress"
	| "interrupted";

export const ChatDebugStatuses: ChatDebugStatus[] = [
	"completed",
	"error",
	"in_progress",
	"interrupted",
];

// From codersdk/chats.go
/**
 * ChatDebugStep is a single step within a debug run.
 */
export interface ChatDebugStep {
	readonly id: string;
	readonly run_id: string;
	readonly chat_id: string;
	readonly step_number: number;
	readonly operation: ChatDebugStepOperation;
	readonly status: ChatDebugStatus;
	readonly history_tip_message_id?: number;
	readonly assistant_message_id?: number;
	// empty interface{} type, falling back to unknown
	readonly normalized_request: Record<string, unknown>;
	// empty interface{} type, falling back to unknown
	readonly normalized_response?: Record<string, unknown>;
	// empty interface{} type, falling back to unknown
	readonly usage?: Record<string, unknown>;
	// empty interface{} type, falling back to unknown
	readonly attempts: readonly Record<string, unknown>[];
	// empty interface{} type, falling back to unknown
	readonly error?: Record<string, unknown>;
	// empty interface{} type, falling back to unknown
	readonly metadata: Record<string, unknown>;
	readonly started_at: string;
	readonly updated_at: string;
	readonly finished_at?: string;
}

// From codersdk/chats.go
export type ChatDebugStepOperation = "generate" | "stream";

export const ChatDebugStepOperations: ChatDebugStepOperation[] = [
	"generate",
	"stream",
];

// From codersdk/chats.go
/**
 * ChatDiffContents represents the resolved diff text for a chat.
 */
export interface ChatDiffContents {
	readonly chat_id: string;
	readonly provider?: string;
	readonly remote_origin?: string;
	readonly branch?: string;
	readonly pull_request_url?: string;
	readonly diff?: string;
}

// From codersdk/chats.go
/**
 * ChatDiffStatus represents cached diff status for a chat. The URL
 * may point to a pull request or a branch page depending on whether
 * a PR has been opened.
 */
export interface ChatDiffStatus {
	readonly chat_id: string;
	readonly remote_origin?: string;
	readonly git_branch?: string;
	readonly url?: string;
	readonly pull_request_state?: string;
	readonly pull_request_title: string;
	readonly pull_request_draft: boolean;
	readonly changes_requested: boolean;
	readonly additions: number;
	readonly deletions: number;
	readonly changed_files: number;
	readonly author_login?: string;
	readonly author_avatar_url?: string;
	readonly base_branch?: string;
	readonly head_branch?: string;
	readonly pr_number?: number;
	readonly commits?: number;
	readonly approved?: boolean;
	readonly reviewer_count?: number;
	readonly refreshed_at?: string;
	readonly stale_at?: string;
}

// From codersdk/chats.go
/**
 * ChatError represents a terminal chat error in persisted chat state or the
 * live stream.
 */
export interface ChatError {
	/**
	 * Message is the normalized, user-facing error message.
	 */
	readonly message: string;
	/**
	 * Detail is optional provider-specific context shown alongside the
	 * normalized error message when available.
	 */
	readonly detail?: string;
	/**
	 * Kind classifies the error for consistent client rendering.
	 */
	readonly kind?: ChatErrorKind;
	/**
	 * Provider identifies the upstream model provider when known.
	 */
	readonly provider?: string;
	/**
	 * Retryable reports whether the underlying error is transient.
	 */
	readonly retryable: boolean;
	/**
	 * StatusCode is the best-effort upstream HTTP status code.
	 */
	readonly status_code?: number;
}

// From codersdk/chats.go
export type ChatErrorKind =
	| "auth"
	| "config"
	| "content_filter"
	| "generic"
	| "hook_denied"
	| "hook_dispatch_failed"
	| "missing_key"
	| "overloaded"
	| "provider_disabled"
	| "rate_limit"
	| "stream_silence_timeout"
	| "timeout"
	| "usage_limit";

export const ChatErrorKinds: ChatErrorKind[] = [
	"auth",
	"config",
	"content_filter",
	"generic",
	"hook_denied",
	"hook_dispatch_failed",
	"missing_key",
	"overloaded",
	"provider_disabled",
	"rate_limit",
	"stream_silence_timeout",
	"timeout",
	"usage_limit",
];

// From codersdk/chats.go
/**
 * ChatFileDownloadURLResponse contains a short-lived URL for downloading a chat file.
 */
export interface ChatFileDownloadURLResponse {
	readonly url: string;
	readonly expires_at: string;
	readonly sha256: string;
	readonly size_bytes: number;
	readonly name: string;
	readonly mime_type: string;
}

// From codersdk/chats.go
/**
 * ChatFileMetadata contains lightweight metadata about a file
 * associated with a chat, excluding the file content itself.
 */
export interface ChatFileMetadata {
	readonly id: string;
	readonly owner_id: string;
	readonly organization_id: string;
	readonly name: string;
	readonly mime_type: string;
	readonly size_bytes: number;
	readonly created_at: string;
}

// From codersdk/chats.go
export interface ChatFilePart {
	readonly type: "file";
	readonly media_type: string;
	readonly name?: string;
	/**
	 * Data holds an inline file's bytes, which JSON carries as a base64 string.
	 */
	readonly data?: string;
	readonly file_id?: string;
}

// From codersdk/chats.go
export interface ChatFileReferencePart {
	readonly type: "file-reference";
	readonly file_name: string;
	readonly start_line: number;
	readonly end_line: number;
	/**
	 * The code content from the diff that was commented on.
	 */
	readonly content: string;
}

// From codersdk/chats.go
/**
 * Chat git watch error messages. These are the user-visible messages
 * the server returns in 400 responses from
 * /api/v2/chats/{id}/stream/git when the chat cannot be
 * observed through a workspace agent.
 * ChatGitWatchAgentStatePrefix is the common prefix of the
 * message produced by ChatGitWatchAgentStateMessage.
 */
export const ChatGitWatchAgentStatePrefix = "Agent state is ";

// From codersdk/chats.go
/**
 * Chat git watch error messages. These are the user-visible messages
 * the server returns in 400 responses from
 * /api/v2/chats/{id}/stream/git when the chat cannot be
 * observed through a workspace agent.
 */
export const ChatGitWatchNoEligibleAgentMessage =
	"No eligible agent found for chat workspace.";

// From codersdk/chats.go
/**
 * Chat git watch error messages. These are the user-visible messages
 * the server returns in 400 responses from
 * /api/v2/chats/{id}/stream/git when the chat cannot be
 * observed through a workspace agent.
 */
export const ChatGitWatchNoWorkspaceMessage = "Chat has no workspace to watch.";

// From codersdk/chats.go
/**
 * Chat git watch error messages. These are the user-visible messages
 * the server returns in 400 responses from
 * /api/v2/chats/{id}/stream/git when the chat cannot be
 * observed through a workspace agent.
 */
export const ChatGitWatchWorkspaceNotFoundMessage = "Chat workspace not found.";

// From codersdk/chats.go
export interface ChatGroup extends Group {
	readonly role: ChatRole;
}

// From codersdk/chats.go
/**
 * ChatHookDeniedResponse is the error body returned when a lifecycle hook
 * denies a synchronous chat operation. Kind lets clients classify the denial
 * without parsing message text.
 */
export interface ChatHookDeniedResponse extends Response {
	readonly kind: ChatErrorKind;
}

// From codersdk/chats.go
/**
 * ChatHookDispatchFailedResponse is the error body returned when a
 * lifecycle hook dispatch fails during a synchronous chat operation.
 * Kind lets clients classify the failure without parsing message text.
 */
export interface ChatHookDispatchFailedResponse extends Response {
	readonly kind: ChatErrorKind;
}

// From codersdk/chats.go
export interface ChatHookNoticePart {
	readonly type: "hook-notice";
	readonly text: string;
}

// From codersdk/chats.go
/**
 * ChatInputPart is a single user input part for creating a chat.
 */
export interface ChatInputPart {
	readonly type: ChatInputPartType;
	readonly text?: string;
	readonly file_id?: string;
	/**
	 * The following fields are only set when Type is
	 * ChatInputPartTypeFileReference.
	 */
	readonly file_name?: string;
	readonly start_line?: number;
	readonly end_line?: number;
	/**
	 * The code content from the diff that was commented on.
	 */
	readonly content?: string;
	/**
	 * The following fields are only set when Type is
	 * ChatInputPartTypeWorkspaceFileReference.
	 */
	readonly workspace_file_path?: string;
	readonly workspace_file_name?: string;
	readonly workspace_file_size?: number;
	readonly workspace_file_media_type?: string;
	/**
	 * WorkspaceFileWorkspaceID is the workspace the file was uploaded
	 * to, as returned by the upload endpoint. It must match the chat's
	 * currently bound workspace.
	 */
	readonly workspace_file_workspace_id?: string;
	/**
	 * The following fields are only set when Type is
	 * ChatInputPartTypeSkillInvocation. The server loads the skill
	 * as the chat owner when the message is sent.
	 */
	readonly skill_source?: ChatSkillSource;
	readonly skill_name?: string;
}

// From codersdk/chats.go
export type ChatInputPartType =
	| "file"
	| "file-reference"
	| "skill-invocation"
	| "text"
	| "workspace-file-reference";

export const ChatInputPartTypes: ChatInputPartType[] = [
	"file",
	"file-reference",
	"skill-invocation",
	"text",
	"workspace-file-reference",
];

// From codersdk/chats.go
export type ChatListSource = "created_by_me" | "shared_with_me";

export const ChatListSources: ChatListSource[] = [
	"created_by_me",
	"shared_with_me",
];

// From codersdk/chats.go
/**
 * ChatMessage represents a single message in a chat.
 */
export interface ChatMessage {
	readonly id: number;
	readonly chat_id: string;
	readonly created_by?: string;
	readonly model_config_id?: string;
	readonly created_at: string;
	readonly role: ChatMessageRole;
	readonly content?: readonly ChatMessagePart[];
	readonly usage?: ChatMessageUsage;
	/**
	 * QueuedMessageID is the ID of the queued message this message was
	 * promoted from. It matches ChatQueuedMessage.ID in the response that
	 * queued the message. It is nil when the message was not promoted from
	 * the queue (edits create a new message without it) or when a server
	 * version that did not record the link created it.
	 */
	readonly queued_message_id?: number;
}

// From codersdk/chats.go
/**
 * ChatMessagePart is a structured chunk of a chat message.
 *
 * WARNING: This type is both an API wire type and a database
 * persistence format. Its JSON layout is stored in the
 * chat_messages.content column. Field additions, renames, type
 * changes, and omitempty behavior all affect backward-compatible
 * deserialization of stored rows. Treat changes to this struct
 * with the same care as a database migration.
 *
 * The variants struct tag declares which discriminated-union
 * variants include each field in the generated TypeScript. Bare
 * name = required, ? suffix = optional. Fields without a variants
 * tag are excluded from the generated union. See
 * scripts/apitypings/main.go for the codegen that reads these.
 *
 * omitempty rules (enforced by TestChatMessagePartVariantTags):
 *   - If a field is required (no ? suffix) in ANY variant, it
 *     must NOT use omitempty. Go would silently drop zero values
 *     that TypeScript expects to always be present.
 *   - If a field is optional (? suffix) in ALL of its variants,
 *     it MUST use omitempty. Sending zero values for fields that
 *     the frontend does not expect adds noise to the wire format
 *     and wastes space in persisted chat_messages rows.
 */
export type ChatMessagePart =
	| ChatTextPart
	| ChatReasoningPart
	| ChatToolCallPart
	| ChatToolResultPart
	| ChatSourcePart
	| ChatFilePart
	| ChatFileReferencePart
	| ChatContextFilePart
	| ChatSkillPart
	| ChatWorkspaceFileReferencePart
	| ChatSkillInvocationPart
	| ChatHookNoticePart;

// From codersdk/chats.go
export type ChatMessagePartType =
	| "context-file"
	| "file"
	| "file-reference"
	| "hook-context"
	| "hook-notice"
	| "reasoning"
	| "skill"
	| "skill-invocation"
	| "source"
	| "text"
	| "tool-call"
	| "tool-result"
	| "workspace-file-reference";

export const ChatMessagePartTypes: ChatMessagePartType[] = [
	"context-file",
	"file",
	"file-reference",
	"hook-context",
	"hook-notice",
	"reasoning",
	"skill",
	"skill-invocation",
	"source",
	"text",
	"tool-call",
	"tool-result",
	"workspace-file-reference",
];

// From codersdk/chats.go
export type ChatMessageRole = "assistant" | "system" | "tool" | "user";

export const ChatMessageRoles: ChatMessageRole[] = [
	"assistant",
	"system",
	"tool",
	"user",
];

// From codersdk/chats.go
/**
 * ChatMessageUsage contains token usage information for a chat message.
 */
export interface ChatMessageUsage {
	readonly input_tokens?: number;
	readonly output_tokens?: number;
	readonly total_tokens?: number;
	/**
	 * ReasoningTokens counts reasoning, which output_tokens already
	 * includes, so do not add the two.
	 */
	readonly reasoning_tokens?: number;
	readonly cache_creation_tokens?: number;
	readonly cache_read_tokens?: number;
	readonly context_limit?: number;
}

// From codersdk/chats.go
/**
 * GetChatMessages returns the messages and queued messages for a chat.
 * ChatMessagesPaginationOptions are optional pagination params for
 * GetChatMessages.
 */
export interface ChatMessagesPaginationOptions {
	readonly BeforeID: number;
	/**
	 * AfterID, when > 0, restricts results to messages with id strictly
	 * greater than AfterID. When set without BeforeID, results come back
	 * in ASCENDING id order so a polling caller can advance its cursor
	 * to max(returned_ids) without gaps. When combined with BeforeID,
	 * results come back in DESC order over the open range
	 * (AfterID, BeforeID).
	 */
	readonly AfterID: number;
	readonly Limit: number;
}

// From codersdk/chats.go
/**
 * ChatMessagesResponse contains the messages and queued messages for a chat.
 */
export interface ChatMessagesResponse {
	readonly messages: readonly ChatMessage[];
	/**
	 * QueuedMessages lists the queued messages in delivery order: steer
	 * messages first, then queue messages.
	 */
	readonly queued_messages: readonly ChatQueuedMessage[];
	readonly has_more: boolean;
	/**
	 * TurnStartID is the ID of the user prompt that starts the turn
	 * containing the page's oldest message. Omitted for after_id-only polls
	 * and when no prompt is at or before that message.
	 */
	readonly turn_start_id?: number;
	/**
	 * SnapshotVersion is the chat's snapshot version, a number that the
	 * server increases each time it changes the chat's messages, queue or
	 * status. The server sets it only when the request has neither
	 * before_id nor after_id. Pass it as the stream's snapshot_version
	 * parameter. The server reads this version before the page's messages
	 * and queued messages, so the page can include changes made at a
	 * higher version. The stream can send changes that are already in the
	 * page.
	 */
	readonly snapshot_version?: number;
}

// From codersdk/chats.go
/**
 * ChatModel is an org-scoped model configuration.
 */
export interface ChatModel {
	readonly id: string;
	readonly organization_id: string;
	readonly ai_provider_id: string;
	readonly model: string;
	readonly display_name: string;
	readonly enabled: boolean;
	readonly is_default: boolean;
	readonly context_limit: number;
	readonly compression_threshold: number;
	readonly model_config?: ChatModelCallConfig;
	/**
	 * ReasoningEfforts lists selectable reasoning effort values through
	 * the model's configured maximum.
	 */
	readonly reasoning_efforts?: readonly string[];
	/**
	 * ComputerUseProvider names the computer use tool that Coder sends for
	 * this model. It is omitted when computer use can't run on the model.
	 */
	readonly computer_use_provider?: ChatComputerUseProvider;
	readonly created_at: string;
	readonly updated_at: string;
}

// From codersdk/chats.go
/**
 * ChatModelACL is the access control list for an organization-scoped chat
 * model. Each principal includes the identity details needed to display and
 * manage the ACL without separate directory lookups.
 */
export interface ChatModelACL {
	readonly users: readonly ChatUser[];
	readonly groups: readonly ChatGroup[];
}

// From codersdk/chats.go
/**
 * ChatModelAnthropicProviderOptions configures Anthropic provider behavior.
 */
export interface ChatModelAnthropicProviderOptions {
	readonly send_reasoning?: boolean;
	readonly thinking?: ChatModelAnthropicThinkingOptions;
	readonly thinking_display?: string;
	readonly disable_parallel_tool_use?: boolean;
	readonly web_search_enabled?: boolean;
	readonly allowed_domains?: readonly string[];
	readonly blocked_domains?: readonly string[];
	readonly context_1m_enabled?: boolean;
}

// From codersdk/chats.go
/**
 * ChatModelAnthropicThinkingOptions configures Anthropic thinking budget.
 */
export interface ChatModelAnthropicThinkingOptions {
	readonly budget_tokens?: number;
}

// From codersdk/chats.go
/**
 * ChatModelCallConfig configures per-call model behavior defaults.
 */
export interface ChatModelCallConfig {
	readonly max_output_tokens?: number;
	readonly temperature?: number;
	readonly top_p?: number;
	readonly top_k?: number;
	readonly presence_penalty?: number;
	readonly frequency_penalty?: number;
	readonly reasoning_effort?: ChatModelReasoningEffortConfig;
	readonly openai_config?: ChatModelOpenAIConfig;
	readonly provider_options?: ChatModelProviderOptions;
}

// From codersdk/chats.go
/**
 * ChatModelGoogleProviderOptions configures Google provider behavior.
 */
export interface ChatModelGoogleProviderOptions {
	readonly thinking_config?: ChatModelGoogleThinkingConfig;
	readonly cached_content?: string;
	readonly safety_settings?: readonly ChatModelGoogleSafetySetting[];
	readonly threshold?: string;
	readonly web_search_enabled?: boolean;
}

// From codersdk/chats.go
/**
 * ChatModelGoogleSafetySetting configures Google safety filtering.
 */
export interface ChatModelGoogleSafetySetting {
	readonly category?: string;
	readonly threshold?: string;
}

// From codersdk/chats.go
/**
 * ChatModelGoogleThinkingConfig configures Google thinking behavior.
 */
export interface ChatModelGoogleThinkingConfig {
	readonly thinking_budget?: number;
	readonly thinking_level?: string;
	readonly include_thoughts?: boolean;
}

// From codersdk/chats.go
/**
 * ChatModelOpenAICompatProviderOptions configures OpenAI-compatible behavior.
 */
export interface ChatModelOpenAICompatProviderOptions {
	readonly user?: string;
}

// From codersdk/chats.go
/**
 * ChatModelOpenAIConfig holds settings applied once when the OpenAI client
 * is built, not per request, including OpenAI-format models on Bedrock.
 */
export interface ChatModelOpenAIConfig {
	readonly use_responses_api?: boolean;
	readonly reasoning_model?: boolean;
}

// From codersdk/chats.go
/**
 * ChatModelOpenAIProviderOptions configures OpenAI provider behavior.
 */
export interface ChatModelOpenAIProviderOptions {
	readonly include?: readonly string[];
	readonly instructions?: string;
	readonly logit_bias?: Record<string, number>;
	readonly log_probs?: boolean;
	readonly top_log_probs?: number;
	readonly max_tool_calls?: number;
	readonly parallel_tool_calls?: boolean;
	readonly user?: string;
	readonly reasoning_summary?: string;
	readonly max_completion_tokens?: number;
	readonly text_verbosity?: string;
	// empty interface{} type, falling back to unknown
	readonly prediction?: Record<string, unknown>;
	readonly store?: boolean;
	// empty interface{} type, falling back to unknown
	readonly metadata?: Record<string, unknown>;
	readonly prompt_cache_key?: string;
	readonly safety_identifier?: string;
	readonly reasoning_mode?: string;
	readonly service_tier?: string;
	readonly structured_outputs?: boolean;
	readonly strict_json_schema?: boolean;
	readonly web_search_enabled?: boolean;
	readonly search_context_size?: string;
	readonly allowed_domains?: readonly string[];
}

// From codersdk/chats.go
/**
 * ChatModelOpenRouterProvider configures OpenRouter routing preferences.
 */
export interface ChatModelOpenRouterProvider {
	readonly order?: readonly string[];
	readonly allow_fallbacks?: boolean;
	readonly require_parameters?: boolean;
	readonly data_collection?: string;
	readonly only?: readonly string[];
	readonly ignore?: readonly string[];
	readonly quantizations?: readonly string[];
	readonly sort?: string;
}

// From codersdk/chats.go
/**
 * ChatModelOpenRouterProviderOptions configures OpenRouter provider behavior.
 */
export interface ChatModelOpenRouterProviderOptions {
	readonly reasoning?: ChatModelReasoningOptions;
	// empty interface{} type, falling back to unknown
	readonly extra_body?: Record<string, unknown>;
	readonly include_usage?: boolean;
	readonly logit_bias?: Record<string, number>;
	readonly log_probs?: boolean;
	readonly parallel_tool_calls?: boolean;
	readonly user?: string;
	readonly provider?: ChatModelOpenRouterProvider;
}

// From codersdk/chats.go
export type ChatModelOverrideContext =
	| "advisor"
	| "compaction"
	| "computer_use"
	| "explore"
	| "general"
	| "title_generation";

export const ChatModelOverrideContexts: ChatModelOverrideContext[] = [
	"advisor",
	"compaction",
	"computer_use",
	"explore",
	"general",
	"title_generation",
];

// From codersdk/chats.go
/**
 * ChatModelOverrideResponse is the response body for one chat model override.
 */
export interface ChatModelOverrideResponse {
	readonly context: ChatModelOverrideContext;
	readonly model_config_id: string;
	readonly reasoning_effort?: string;
}

// From codersdk/chats.go
/**
 * ChatModelOverridesResponse is the response body for organization chat model overrides.
 */
export interface ChatModelOverridesResponse {
	readonly overrides: readonly ChatModelOverrideResponse[];
}

// From codersdk/chats.go
/**
 * ChatModelProviderDescriptor is the redacted view of an AI provider carried
 * on the org model collection response. It carries only the capability
 * metadata the Models UI needs; key material, base URLs, and headers are
 * never exposed. The fields mirror the provider descriptors returned by the
 * organization-scoped chat models collection.
 */
export interface ChatModelProviderDescriptor {
	readonly id: string;
	readonly type: string;
	readonly display_name: string;
	readonly icon: string;
	readonly enabled: boolean;
	readonly has_api_key: boolean;
	readonly has_user_api_key: boolean;
	readonly has_effective_api_key: boolean;
	readonly allow_user_api_key: boolean;
	readonly available: boolean;
	readonly unavailable_reason?: ChatModelProviderUnavailableReason;
}

// From codersdk/chats.go
/**
 * ChatModelProviderOptions contains typed provider-specific options.
 *
 * Note: Azure models use the `openai` options shape.
 * Note: Bedrock models use the `anthropic` options shape.
 */
export interface ChatModelProviderOptions {
	readonly openai?: ChatModelOpenAIProviderOptions;
	readonly anthropic?: ChatModelAnthropicProviderOptions;
	readonly google?: ChatModelGoogleProviderOptions;
	readonly openaicompat?: ChatModelOpenAICompatProviderOptions;
	readonly openrouter?: ChatModelOpenRouterProviderOptions;
	readonly vercel?: ChatModelVercelProviderOptions;
}

// From codersdk/chats.go
export type ChatModelProviderUnavailableReason =
	| "fetch_failed"
	| "missing_api_key"
	| "user_api_key_required";

export const ChatModelProviderUnavailableReasons: ChatModelProviderUnavailableReason[] =
	["fetch_failed", "missing_api_key", "user_api_key_required"];

// From codersdk/chats.go
/**
 * ChatModelReasoningEffortConfig configures per-model reasoning effort
 * bounds. When configured, Default and Max must both be provided before
 * storing.
 */
export interface ChatModelReasoningEffortConfig {
	readonly default?: string;
	readonly max?: string;
}

// From codersdk/chats.go
/**
 * Reasoning effort levels, ordered low to high for clamping and comparison.
 */
export const ChatModelReasoningEffortHigh = "high";

// From codersdk/chats.go
/**
 * Reasoning effort levels, ordered low to high for clamping and comparison.
 */
export const ChatModelReasoningEffortLow = "low";

// From codersdk/chats.go
/**
 * Reasoning effort levels, ordered low to high for clamping and comparison.
 */
export const ChatModelReasoningEffortMax = "max";

// From codersdk/chats.go
/**
 * Reasoning effort levels, ordered low to high for clamping and comparison.
 */
export const ChatModelReasoningEffortMedium = "medium";

// From codersdk/chats.go
/**
 * Reasoning effort levels, ordered low to high for clamping and comparison.
 */
export const ChatModelReasoningEffortMinimal = "minimal";

// From codersdk/chats.go
/**
 * Reasoning effort levels, ordered low to high for clamping and comparison.
 */
export const ChatModelReasoningEffortNone = "none";

// From codersdk/chats.go
/**
 * Reasoning effort levels, ordered low to high for clamping and comparison.
 */
export const ChatModelReasoningEffortXHigh = "xhigh";

// From codersdk/chats.go
/**
 * ChatModelReasoningOptions configures reasoning behavior for model
 * providers that support it.
 */
export interface ChatModelReasoningOptions {
	readonly enabled?: boolean;
	readonly exclude?: boolean;
	readonly max_tokens?: number;
}

// From codersdk/chats.go
/**
 * ChatModelVercelGatewayProviderOptions configures Vercel routing behavior.
 */
export interface ChatModelVercelGatewayProviderOptions {
	readonly order?: readonly string[];
	readonly models?: readonly string[];
}

// From codersdk/chats.go
/**
 * ChatModelVercelProviderOptions configures Vercel provider behavior.
 */
export interface ChatModelVercelProviderOptions {
	readonly reasoning?: ChatModelReasoningOptions;
	readonly providerOptions?: ChatModelVercelGatewayProviderOptions;
	readonly user?: string;
	readonly logit_bias?: Record<string, number>;
	readonly logprobs?: boolean;
	readonly top_logprobs?: number;
	readonly parallel_tool_calls?: boolean;
	// empty interface{} type, falling back to unknown
	readonly extra_body?: Record<string, unknown>;
}

// From codersdk/chats.go
/**
 * ChatPersonalModelOverride is a resolved user personal model override.
 */
export interface ChatPersonalModelOverride {
	readonly context: ChatPersonalModelOverrideContext;
	readonly mode: ChatPersonalModelOverrideMode;
	readonly model_config_id: string;
	readonly reasoning_effort?: string;
	readonly is_set: boolean;
}

// From codersdk/chats.go
export type ChatPersonalModelOverrideContext = "explore" | "general" | "root";

export const ChatPersonalModelOverrideContexts: ChatPersonalModelOverrideContext[] =
	["explore", "general", "root"];

// From codersdk/chats.go
/**
 * ChatPersonalModelOverrideDeploymentDefaults describes the deployment-level
 * defaults used when a personal override selects deployment_default.
 */
export interface ChatPersonalModelOverrideDeploymentDefaults {
	readonly general: ChatModelOverrideResponse;
	readonly explore: ChatModelOverrideResponse;
}

// From codersdk/chats.go
export type ChatPersonalModelOverrideMode =
	| "chat_default"
	| "deployment_default"
	| "model";

export const ChatPersonalModelOverrideModes: ChatPersonalModelOverrideMode[] = [
	"chat_default",
	"deployment_default",
	"model",
];

// From codersdk/chats.go
/**
 * ChatPersonalModelOverridesAdminSettings describes whether users may manage
 * personal model override settings.
 */
export interface ChatPersonalModelOverridesAdminSettings {
	readonly allow_users: boolean;
}

// From codersdk/chats.go
export type ChatPlanMode = "plan";

// From codersdk/chats.go
/**
 * ChatPlanModeInstructionsResponse is the response body for the
 * plan mode instructions configuration endpoint.
 */
export interface ChatPlanModeInstructionsResponse {
	readonly plan_mode_instructions: string;
}

export const ChatPlanModes: ChatPlanMode[] = ["plan"];

// From codersdk/chats.go
/**
 * ChatProject groups related chats in an organization.
 */
export interface ChatProject {
	readonly id: string;
	readonly organization_id: string;
	readonly owner_id: string;
	/**
	 * Name is a display label and is not unique; ID identifies the project.
	 */
	readonly name: string;
	readonly description: string;
	/**
	 * Icon is a URL, typically an emoji image under /emojis, or empty for the
	 * default folder glyph.
	 */
	readonly icon: string;
	/**
	 * LimitTemplates restricts the project's chats to its attached
	 * templates, and to none when nothing is attached. When false, the chats
	 * can use every template their owner can use.
	 */
	readonly limit_templates: boolean;
	/**
	 * Templates are the attached templates the caller can access. Deprecated
	 * templates and templates that do not allow agents are left out.
	 */
	readonly templates: readonly ChatProjectTemplate[];
	/**
	 * HiddenTemplateCount is the number of attached templates the caller
	 * cannot access. Nothing else about them is returned.
	 */
	readonly hidden_template_count: number;
	/**
	 * DefaultTemplate is omitted when the project has none or the caller
	 * cannot access it.
	 */
	readonly default_template?: ChatProjectDefaultTemplate;
	readonly created_at: string;
	readonly updated_at: string;
	readonly permissions: ChatProjectPermissions;
}

// From codersdk/chats.go
/**
 * ChatProjectACL lists who a chat project is shared with and who owns
 * it. The Everyone group's ID is the organization ID.
 */
export interface ChatProjectACL {
	/**
	 * Owner is the project owner, who is never listed in Users.
	 */
	readonly owner: MinimalUser;
	readonly users: readonly ChatProjectUser[];
	readonly groups: readonly ChatProjectGroup[];
}

// From codersdk/chats.go
/**
 * ChatProjectDefaultTemplate is the attached template a project recommends
 * to its chats, with the preset or parameter values to create workspaces
 * from it.
 */
export interface ChatProjectDefaultTemplate {
	readonly template_id: string;
	/**
	 * PresetID is a preset of the template's active version, applied when a
	 * chat creates a workspace from the template without choosing a preset.
	 * It is mutually exclusive with Parameters.
	 */
	readonly preset_id?: string;
	/**
	 * Parameters are parameter values, keyed by name, applied when a chat
	 * creates a workspace from the template. Values the chat passes take
	 * precedence.
	 */
	readonly parameters?: Record<string, string>;
}

// From codersdk/chats.go
export interface ChatProjectGroup extends Group {
	readonly role: ChatProjectRole;
}

// From codersdk/chats.go
/**
 * ChatProjectInstructions are instructions added to the system prompt of
 * every chat in a project, except chats whose owner can no longer use the
 * project. A project without instructions has an empty Instructions
 * string and nil UpdatedBy and UpdatedAt.
 */
export interface ChatProjectInstructions {
	readonly project_id: string;
	readonly instructions: string;
	/**
	 * UpdatedBy is the user who last changed the instructions. It is nil
	 * when the instructions are unset or the user was deleted.
	 */
	readonly updated_by: MinimalUser | null;
	readonly updated_at: string | null;
}

// From codersdk/chats.go
/**
 * ChatProjectMemory is a durable memory shared by chats in a project.
 */
export interface ChatProjectMemory {
	readonly id: string;
	readonly project_id: string;
	readonly organization_id: string;
	readonly name: string;
	readonly description: string;
	readonly body: string;
	readonly created_by: string;
	readonly created_by_username: string;
	readonly created_at: string;
}

// From codersdk/chats.go
/**
 * ChatProjectPermissions are the actions the caller may take on a project.
 */
export interface ChatProjectPermissions {
	readonly update: boolean;
	readonly delete: boolean;
	readonly share: boolean;
}

// From codersdk/chats.go
export type ChatProjectRole = "admin" | "" | "use";

export const ChatProjectRoles: ChatProjectRole[] = ["admin", "", "use"];

// From codersdk/chats.go
/**
 * ChatProjectTemplate is a workspace template attached to a chat project.
 * Attaching a template does not grant access to it.
 */
export interface ChatProjectTemplate {
	readonly id: string;
	readonly name: string;
	readonly display_name: string;
	readonly icon: string;
}

// From codersdk/chats.go
export interface ChatProjectUser extends MinimalUser {
	readonly role: ChatProjectRole;
}

// From codersdk/chats.go
/**
 * ChatPrompt is a single user-authored prompt in a chat, returned by
 * GET /api/v2/chats/{chat}/prompts. The text field contains
 * the concatenated text payload of the underlying chat message; non-text
 * parts (tool calls, files, attachments) are omitted by the server.
 */
export interface ChatPrompt {
	readonly id: number;
	readonly text: string;
}

// From codersdk/chats.go
/**
 * ChatPromptsOptions are optional query parameters for GetChatPrompts.
 */
export interface ChatPromptsOptions {
	/**
	 * Limit caps the number of prompts returned. The server enforces a
	 * minimum of 1 and a maximum of 2000; passing 0 (or negative)
	 * applies the server-side default of 500.
	 */
	readonly Limit: number;
}

// From codersdk/chats.go
/**
 * ChatPromptsResponse is the payload of
 * GET /api/v2/chats/{chat}/prompts. Prompts are returned
 * newest first so the client can index directly into the slice for
 * up/down arrow history cycling.
 */
export interface ChatPromptsResponse {
	readonly prompts: readonly ChatPrompt[];
}

// From codersdk/chats.go
/**
 * ChatProviderConfig is an admin-managed provider configuration.
 */
export interface ChatProviderConfig {
	readonly id: string;
	readonly provider: string;
	readonly display_name: string;
	readonly icon: string;
	readonly enabled: boolean;
	readonly has_api_key: boolean;
	readonly central_api_key_enabled: boolean;
	readonly allow_user_api_key: boolean;
	readonly allow_central_api_key_fallback: boolean;
	readonly base_url?: string;
	readonly source: ChatProviderConfigSource;
	readonly created_at?: string;
	readonly updated_at?: string;
}

// From codersdk/chats.go
export type ChatProviderConfigSource = "database" | "env_preset" | "supported";

export const ChatProviderConfigSources: ChatProviderConfigSource[] = [
	"database",
	"env_preset",
	"supported",
];

// From codersdk/chats.go
/**
 * ChatQueuedMessage represents a queued message waiting to be processed.
 */
export interface ChatQueuedMessage {
	readonly id: number;
	readonly chat_id: string;
	readonly model_config_id?: string;
	readonly content: readonly ChatMessagePart[];
	/**
	 * BusyBehavior is the lane of the message. Steer messages go in
	 * before the next model call, and queue messages go in after the
	 * turn ends.
	 */
	readonly busy_behavior: ChatBusyBehavior;
	readonly created_at: string;
	readonly reasoning_effort?: string;
	/**
	 * EditingSince is set while the owner edits the message. A message
	 * under edit and every message behind it wait until the edit ends. A
	 * steer message under edit also holds the steer messages ahead of
	 * it. A turn that ends at a message under edit pauses the chat.
	 */
	readonly editing_since?: string;
}

// From codersdk/chats.go
export interface ChatReasoningPart {
	readonly type: "reasoning";
	readonly text: string;
	/**
	 * CreatedAt is the timestamp this part carries. The semantics
	 * depend on the part type: for tool-call and tool-result parts
	 * it is the time the call was emitted or the result was
	 * produced (tool duration is the result's created_at minus the
	 * call's created_at); for reasoning parts it is the time
	 * reasoning started streaming.
	 */
	readonly created_at?: string;
	/**
	 * CompletedAt is the time a reasoning part finished streaming,
	 * so reasoning duration can be computed as completed_at minus
	 * created_at. For interrupted reasoning, this is the
	 * interruption time. Absent when reasoning timestamp data was
	 * not recorded (e.g. messages persisted before this feature
	 * was added).
	 */
	readonly completed_at?: string;
}

// From codersdk/chats.go
/**
 * ChatRetentionDaysResponse contains the current chat retention setting.
 */
export interface ChatRetentionDaysResponse {
	readonly retention_days: number;
}

// From codersdk/chats.go
export type ChatRole = "" | "read";

export const ChatRoles: ChatRole[] = ["", "read"];

// From codersdk/chats.go
export interface ChatSkillInvocationPart {
	readonly type: "skill-invocation";
	/**
	 * SkillName is the kebab-case name of the skill.
	 */
	readonly skill_name: string;
	/**
	 * SkillSource is where the invoked skill of a skill-invocation
	 * part is stored.
	 */
	readonly skill_source: ChatSkillSource;
}

// From codersdk/chats.go
export interface ChatSkillPart {
	readonly type: "skill";
	/**
	 * SkillName is the kebab-case name of the skill.
	 */
	readonly skill_name: string;
	/**
	 * SkillDescription is the short description from the skill's
	 * SKILL.md frontmatter.
	 */
	readonly skill_description?: string;
}

// From codersdk/chats.go
export type ChatSkillSource = "org" | "personal" | "project" | "workspace";

export const ChatSkillSources: ChatSkillSource[] = [
	"org",
	"personal",
	"project",
	"workspace",
];

// From codersdk/chats.go
export interface ChatSourcePart {
	readonly type: "source";
	readonly url: string;
	readonly tool_call_id?: string;
	readonly source_id?: string;
	readonly title?: string;
}

// From codersdk/chats.go
export type ChatStatus =
	| "error"
	| "interrupting"
	| "paused"
	| "requires_action"
	| "running"
	| "waiting";

export const ChatStatuses: ChatStatus[] = [
	"error",
	"interrupting",
	"paused",
	"requires_action",
	"running",
	"waiting",
];

// From codersdk/chats.go
/**
 * ChatStreamActionRequired is the payload of an action_required stream event.
 */
export interface ChatStreamActionRequired {
	readonly tool_calls: readonly ChatStreamToolCall[];
}

// From codersdk/chats.go
/**
 * ChatStreamEvent represents a real-time update for chat streaming.
 */
export interface ChatStreamEvent {
	readonly type: ChatStreamEventType;
	readonly chat_id: string;
	readonly message?: ChatMessage;
	readonly message_part?: ChatStreamMessagePart;
	readonly status?: ChatStreamStatus;
	readonly error?: ChatError;
	readonly retry?: ChatStreamRetry;
	/**
	 * QueuedMessages lists the queued messages in delivery order: steer
	 * messages first, then queue messages.
	 */
	readonly queued_messages?: readonly ChatQueuedMessage[];
	readonly action_required?: ChatStreamActionRequired;
	/**
	 * HistoryReset is set on history_reset events of streams opened with a
	 * snapshot_version.
	 */
	readonly history_reset?: ChatStreamHistoryReset;
	/**
	 * SnapshotVersion is set on the message, queue_update and history_reset
	 * events of streams opened with a snapshot_version. It is the chat's
	 * snapshot version when the change that the event reports was made. To
	 * reconnect, open the stream with the highest one received from the
	 * messages page or from events.
	 */
	readonly snapshot_version?: number;
}

// From codersdk/chats.go
export type ChatStreamEventType =
	| "action_required"
	| "error"
	| "history_reset"
	| "message"
	| "message_part"
	| "preview_reset"
	| "queue_update"
	| "retry"
	| "status";

export const ChatStreamEventTypes: ChatStreamEventType[] = [
	"action_required",
	"error",
	"history_reset",
	"message",
	"message_part",
	"preview_reset",
	"queue_update",
	"retry",
	"status",
];

// From codersdk/chats.go
/**
 * ChatStreamHistoryReset identifies the messages that an edit deleted.
 */
export interface ChatStreamHistoryReset {
	/**
	 * FromMessageID is the ID of a message that was edited. The edit deleted
	 * that message and every message after it. When managing history state,
	 * delete every message with this ID or higher. The messages that follow
	 * were written by the edit or after it and should be kept.
	 */
	readonly from_message_id: number;
}

// From codersdk/chats.go
/**
 * ChatStreamMessagePart is a streamed message part update.
 */
export interface ChatStreamMessagePart {
	readonly role?: ChatMessageRole;
	readonly part: ChatMessagePart;
	readonly history_version?: number;
	readonly generation_attempt?: number;
	readonly seq?: number;
}

// From codersdk/chats.go
/**
 * ChatStreamRetry represents an auto-retry status event in the stream.
 * Published when the server automatically retries a failed LLM call.
 */
export interface ChatStreamRetry {
	/**
	 * Attempt is the 1-indexed retry attempt number.
	 */
	readonly attempt: number;
	/**
	 * DelayMs is the backoff delay in milliseconds before the retry.
	 */
	readonly delay_ms: number;
	/**
	 * Error is the normalized error message from the failed attempt.
	 */
	readonly error: string;
	/**
	 * Kind classifies the retry reason for consistent client rendering.
	 */
	readonly kind?: ChatErrorKind;
	/**
	 * Provider identifies the upstream model provider when known.
	 */
	readonly provider?: string;
	/**
	 * StatusCode is the best-effort upstream HTTP status code.
	 */
	readonly status_code?: number;
	/**
	 * RetryingAt is the timestamp when the retry will be attempted.
	 */
	readonly retrying_at: string;
}

// From codersdk/chats.go
/**
 * ChatStreamStatus represents an updated chat status.
 */
export interface ChatStreamStatus {
	readonly status: ChatStatus;
}

// From codersdk/chats.go
/**
 * ChatStreamToolCall describes a pending dynamic tool call that the client
 * must execute.
 */
export interface ChatStreamToolCall {
	readonly tool_call_id: string;
	readonly tool_name: string;
	readonly args: string;
}

// From codersdk/chats.go
/**
 * ChatSystemPromptResponse is the response body for the chat system prompt
 * configuration endpoint.
 */
export interface ChatSystemPromptResponse {
	readonly system_prompt: string;
	readonly include_default_system_prompt: boolean;
	readonly default_system_prompt: string;
}

// From codersdk/chats.go
export interface ChatTextPart {
	readonly type: "text";
	readonly text: string;
	/**
	 * Narration marks assistant text that the model labeled as commentary
	 * on its work rather than its answer. Only providers that label their
	 * output set it.
	 */
	readonly narration?: boolean;
}

// From codersdk/chats.go
export type ChatTitleSource = "fallback" | "generated" | "user";

export const ChatTitleSources: ChatTitleSource[] = [
	"fallback",
	"generated",
	"user",
];

// From codersdk/chats.go
export interface ChatToolCallPart {
	readonly type: "tool-call";
	readonly tool_call_id?: string;
	readonly tool_name?: string;
	readonly mcp_server_config_id?: string;
	readonly args?: Record<string, string>;
	readonly args_delta?: string;
	/**
	 * ParsedCommands holds parsed programs from an execute tool call's
	 * shell command, one entry per simple command in source order. Each
	 * entry is [program] or [program, arg] where arg is the first non-flag
	 * positional argument. Program names are normalized to their base
	 * name (e.g. /usr/bin/go becomes go). Only populated when ToolName
	 * is "execute" and the command parses successfully; nil otherwise.
	 */
	readonly parsed_commands?: readonly string[][];
	/**
	 * ProviderExecuted indicates the tool call was executed by
	 * the provider (e.g. Anthropic computer use).
	 */
	readonly provider_executed?: boolean;
	/**
	 * HookRewritten indicates that a lifecycle hook replaced model-proposed tool input.
	 */
	readonly hook_rewritten?: boolean;
	/**
	 * CreatedAt is the timestamp this part carries. The semantics
	 * depend on the part type: for tool-call and tool-result parts
	 * it is the time the call was emitted or the result was
	 * produced (tool duration is the result's created_at minus the
	 * call's created_at); for reasoning parts it is the time
	 * reasoning started streaming.
	 */
	readonly created_at?: string;
}

// From codersdk/chats.go
export interface ChatToolResultPart {
	readonly type: "tool-result";
	readonly tool_call_id?: string;
	readonly tool_name?: string;
	readonly mcp_server_config_id?: string;
	/**
	 * Result is the tool output, which can be any JSON value.
	 */
	readonly result?: unknown;
	readonly result_delta?: string;
	readonly reasoning_delta?: string;
	readonly result_reset?: boolean;
	readonly is_error?: boolean;
	readonly is_media?: boolean;
	/**
	 * ProviderExecuted indicates the tool call was executed by
	 * the provider (e.g. Anthropic computer use).
	 */
	readonly provider_executed?: boolean;
	/**
	 * CreatedAt is the timestamp this part carries. The semantics
	 * depend on the part type: for tool-call and tool-result parts
	 * it is the time the call was emitted or the result was
	 * produced (tool duration is the result's created_at minus the
	 * call's created_at); for reasoning parts it is the time
	 * reasoning started streaming.
	 */
	readonly created_at?: string;
}

// From codersdk/chats.go
/**
 * ChatUnsupportedProvider is a configured provider the Agents harness cannot
 * use.
 */
export interface ChatUnsupportedProvider {
	/**
	 * Provider is the provider type, e.g. "copilot".
	 */
	readonly provider: string;
	readonly display_name: string;
}

// From codersdk/chats.go
export interface ChatUser extends MinimalUser {
	readonly role: ChatRole;
}

// From codersdk/chats.go
/**
 * ChatWatchEvent represents an event from the global chat watch stream.
 * It delivers lifecycle events (created, status change, summary change,
 * title change) for all of the authenticated user's chats. When Kind is
 * ActionRequired, ToolCalls contains the pending dynamic tool
 * invocations the client must execute and submit back.
 */
export interface ChatWatchEvent {
	readonly kind: ChatWatchEventKind;
	readonly chat: Chat;
	readonly tool_calls?: readonly ChatStreamToolCall[];
	/**
	 * ChangedDiffStatus is set when Kind is
	 * ChatWatchEventKindDiffStatusChange. It identifies the ref that
	 * changed.
	 */
	readonly changed_diff_status?: ChangedDiffStatus;
}

// From codersdk/chats.go
export type ChatWatchEventKind =
	| "action_required"
	| "chat_summary_change"
	| "context_dirty"
	| "created"
	| "deleted"
	| "diff_status_change"
	| "project_change"
	| "status_change"
	| "summary_change"
	| "title_change";

export const ChatWatchEventKinds: ChatWatchEventKind[] = [
	"action_required",
	"chat_summary_change",
	"context_dirty",
	"created",
	"deleted",
	"diff_status_change",
	"project_change",
	"status_change",
	"summary_change",
	"title_change",
];

// From codersdk/chats.go
export interface ChatWorkspaceFileReferencePart {
	readonly type: "workspace-file-reference";
	/**
	 * WorkspaceFilePath is the absolute path of a workspace upload.
	 * The bytes live on the workspace filesystem; only metadata is
	 * persisted on the message.
	 */
	readonly workspace_file_path: string;
	/**
	 * WorkspaceFileName is the sanitized basename of a workspace upload.
	 */
	readonly workspace_file_name: string;
	/**
	 * WorkspaceFileSize is the byte size of a workspace upload.
	 */
	readonly workspace_file_size: number;
	/**
	 * WorkspaceFileWorkspaceID identifies the workspace whose
	 * filesystem holds the uploaded bytes. References are only
	 * readable while the chat stays bound to that workspace.
	 */
	readonly workspace_file_workspace_id: string;
	/**
	 * WorkspaceFileMediaType is the best-effort declared MIME type.
	 */
	readonly workspace_file_media_type?: string;
}

// From codersdk/chats.go
/**
 * ChatWorkspaceTTLResponse is the response for getting the chat
 * workspace TTL setting.
 */
export interface ChatWorkspaceTTLResponse {
	/**
	 * WorkspaceTTLMillis is the workspace TTL in milliseconds.
	 * Zero means disabled; the template's own autostop setting applies.
	 */
	readonly workspace_ttl_ms: number;
}

// From codersdk/chats.go
/**
 * CreateChatMessageRequest is the request to add a message to a chat.
 */
export interface CreateChatMessageRequest {
	readonly content: readonly ChatInputPart[];
	readonly model_config_id?: string;
	readonly mcp_server_ids?: string[];
	/**
	 * InlineMCPServers replaces the inline MCP servers.
	 * nil: no change, empty: remove all.
	 */
	readonly inline_mcp_servers?: InlineMCPServerRequest[];
	/**
	 * BusyBehavior controls when the message reaches the agent if the
	 * chat is busy. "steer", the default, delivers it before the next
	 * model call. "queue" delivers it after the active turn ends.
	 */
	readonly busy_behavior?: ChatBusyBehavior;
	/**
	 * PlanMode switches the chat's persistent plan mode.
	 * nil: no change, ptr to "plan": enable, ptr to "": clear.
	 */
	readonly plan_mode?: ChatPlanMode;
	readonly reasoning_effort?: string;
}

// From codersdk/chats.go
/**
 * CreateChatMessageResponse is the response from adding a message to a chat.
 */
export interface CreateChatMessageResponse {
	readonly message?: ChatMessage;
	/**
	 * Messages contains all user-visible messages inserted by the send, in
	 * insertion order. A send to an errored or paused chat can also insert
	 * queued messages: a steer send inserts the queued steer messages
	 * before the new message, and a queue send to an errored chat inserts
	 * the steer lane, or the first queue message when that lane is empty.
	 * Clients must upsert the full batch.
	 */
	readonly messages?: readonly ChatMessage[];
	readonly queued_message?: ChatQueuedMessage;
	readonly queued: boolean;
	readonly warnings?: readonly string[];
}

// From codersdk/chats.go
/**
 * CreateChatModelRequest is the request body for an organization-scoped
 * ChatModel. AIProviderID, Model, and a positive ContextLimit are required.
 * Enabled defaults to true. IsDefault defaults to false when the organization
 * already has a default model. The first model created in an organization is
 * automatically promoted to default. CompressionThreshold defaults to 70, or
 * 30 when ContextLimit is at least 500k tokens. An omitted ModelConfig uses the
 * provider defaults.
 */
export interface CreateChatModelRequest {
	readonly ai_provider_id?: string;
	readonly model: string;
	readonly display_name?: string;
	readonly enabled?: boolean;
	readonly is_default?: boolean;
	readonly context_limit?: number;
	readonly compression_threshold?: number;
	readonly model_config?: ChatModelCallConfig;
}

// From codersdk/chats.go
export interface CreateChatProjectMemoryRequest {
	readonly name: string;
	readonly description: string;
	readonly body: string;
}

// From codersdk/chats.go
/**
 * CreateChatProjectRequest creates a chat project in the organization named
 * by the route.
 */
export interface CreateChatProjectRequest {
	readonly name: string;
	readonly description: string;
	readonly icon?: string;
	/**
	 * LimitTemplates restricts the project's chats to TemplateIDs.
	 */
	readonly limit_templates?: boolean;
	/**
	 * TemplateIDs are attached to the new project.
	 */
	readonly template_ids?: readonly string[];
	/**
	 * DefaultTemplate must name one of TemplateIDs.
	 */
	readonly default_template?: ChatProjectDefaultTemplate;
}

// From codersdk/chats.go
/**
 * CreateChatRequest is the request to create a new chat.
 */
export interface CreateChatRequest {
	readonly organization_id: string;
	/**
	 * OwnerID makes another user the chat owner. It defaults to the
	 * caller. The chat runs with the owner's credentials, so setting it
	 * requires site-wide authority over that user.
	 */
	readonly owner_id?: string;
	/**
	 * Content is the initial user message. It is optional: when
	 * empty, the chat is created idle with no initial user message
	 * and generation starts with the first message POSTed to
	 * /chats/{chat}/messages.
	 */
	readonly content: readonly ChatInputPart[];
	/**
	 * Title, when set, is stored as the user title and automatic title
	 * generation does not run. It is trimmed and must then be non-empty
	 * and at most 200 Unicode code points (MaxChatTitleRunes), else the
	 * request fails with 400. When omitted, the title is derived from the
	 * first prompt and may later be replaced by a generated title.
	 */
	readonly title?: string;
	readonly system_prompt?: string;
	readonly workspace_id?: string;
	readonly project_id?: string;
	readonly model_config_id?: string;
	readonly reasoning_effort?: string;
	readonly mcp_server_ids?: readonly string[];
	readonly labels?: Record<string, string>;
	/**
	 * UnsafeDynamicTools declares client-executed tools that the
	 * LLM can invoke. This API is highly experimental and highly
	 * subject to change.
	 */
	readonly unsafe_dynamic_tools?: readonly DynamicTool[];
	/**
	 * InlineMCPServers declares MCP servers by value on this chat, next
	 * to the org-configured servers selected by MCPServerIDs. Experimental.
	 */
	readonly inline_mcp_servers?: readonly InlineMCPServerRequest[];
	readonly plan_mode?: ChatPlanMode;
	readonly client_type?: ChatClientType;
}

// From codersdk/mcp.go
/**
 * CreateMCPServerConfigRequest is the request to create a new MCP server config.
 */
export interface CreateMCPServerConfigRequest {
	readonly display_name: string;
	readonly slug: string;
	readonly description: string;
	readonly icon_url: string;
	readonly transport: string;
	readonly url: string;
	readonly auth_type: string;
	readonly oauth2_client_id?: string;
	readonly oauth2_client_secret?: string;
	readonly oauth2_auth_url?: string;
	readonly oauth2_token_url?: string;
	/**
	 * OAuth2RevocationURL is the provider's RFC 7009 revocation
	 * endpoint; auto-populated by OAuth2 discovery when omitted.
	 */
	readonly oauth2_revocation_url?: string;
	/**
	 * OAuth2Resource is the RFC 8707 resource indicator sent on OAuth2
	 * requests when set. Auto-discovery fills it if empty.
	 */
	readonly oauth2_resource?: string;
	readonly oauth2_scopes?: string;
	readonly api_key_header?: string;
	readonly api_key_value?: string;
	readonly custom_headers?: Record<string, string>;
	/**
	 * OAuth2ClientRegistration selects how Coder gets the OAuth2 client.
	 * With "dynamic", Coder discovers the authorization server of URL and
	 * registers a client (RFC 7591), so the client ID, client secret, auth
	 * URL, and token URL must be empty. With "manual", the client ID, auth
	 * URL, and token URL are required. When empty, Coder uses "dynamic" if
	 * those three fields are empty, and "manual" otherwise.
	 */
	readonly oauth2_client_registration?: MCPServerOAuth2ClientRegistration;
	readonly tool_allow_list?: readonly string[];
	readonly tool_deny_list?: readonly string[];
	readonly availability: string;
	readonly enabled: boolean;
	readonly model_intent: boolean;
	readonly allow_in_plan_mode: boolean;
	/**
	 * ForwardCoderHeaders, when true, forwards Coder identity
	 * headers on every outgoing MCP request. See MCPServerConfig.
	 */
	readonly forward_coder_headers: boolean;
	/**
	 * SigningSecret signs forwarded identity headers and request bodies.
	 * Configure the same secret on the MCP server. It is never returned.
	 */
	readonly signing_secret?: string;
}

// From codersdk/chats.go
/**
 * CreateUserChatProviderKeyRequest creates or replaces a user's API key
 * for a provider.
 */
export interface CreateUserChatProviderKeyRequest {
	readonly api_key: string;
}

// From codersdk/workspaceagents.go
export interface DERPRegion {
	readonly preferred: boolean;
	readonly latency_ms: number;
}

// From codersdk/chats.go
/**
 * DefaultChatAutoArchiveDays is the default auto-archive window, in
 * days, applied when no site config row exists. Zero disables
 * auto-archival.
 */
export const DefaultChatAutoArchiveDays = 0;

// From codersdk/chats.go
/**
 * DefaultChatDebugRetentionDays is the default chat debug run retention
 * window, in days, applied when no site config row exists. Set the
 * config value to zero to disable the purge.
 */
export const DefaultChatDebugRetentionDays = 30;

// From codersdk/chats.go
/**
 * Defaults for the chat limits in [ChatConfig].
 * DefaultChatMaxAttachmentsPerChat is the default maximum number of
 * files linked to a chat.
 */
export const DefaultChatMaxAttachmentsPerChat = 50;

// From codersdk/chats.go
/**
 * Defaults for the chat limits in [ChatConfig].
 * DefaultChatMaxConcurrentRecordingUploads is the default maximum
 * number of virtual desktop recordings that each Coder server stores
 * at the same time.
 */
export const DefaultChatMaxConcurrentRecordingUploads = 25;

// From codersdk/chats.go
/**
 * Defaults for the chat limits in [ChatConfig].
 * DefaultChatMaxGenerationRetries is the default maximum number of
 * consecutive retries after a model generation fails with a transient
 * error.
 */
export const DefaultChatMaxGenerationRetries = 25;

// From codersdk/chats.go
/**
 * Defaults for the chat limits in [ChatConfig].
 * DefaultChatMaxPromptBytes is the default maximum size in bytes of the
 * deployment system prompt, the plan mode instructions, and each
 * user's custom prompt.
 */
export const DefaultChatMaxPromptBytes = 131072;

// From codersdk/chats.go
/**
 * Defaults for the chat limits in [ChatConfig].
 * DefaultChatMaxQueuedMessagesPerChat is the default maximum number of
 * messages that can be queued in a chat.
 */
export const DefaultChatMaxQueuedMessagesPerChat = 20;

// From codersdk/chats.go
/**
 * Defaults for the chat limits in [ChatConfig].
 * DefaultChatMaxStepsPerTurn is the default maximum number of steps in
 * a chat turn.
 */
export const DefaultChatMaxStepsPerTurn = 1200;

// From codersdk/chats.go
/**
 * DefaultChatWorkspaceTTL is the default TTL for chat workspaces.
 * Zero means disabled; the template's own autostop setting applies.
 */
export const DefaultChatWorkspaceTTL = 0;

// From codersdk/chats.go
/**
 * DiffStatusRef identifies one ref that a chat tracks. A chat has
 * one diff status for each ref.
 */
export interface DiffStatusRef {
	readonly remote_origin: string;
	readonly git_branch: string;
}

// From codersdk/workspaceagents.go
export type DisplayApp =
	| "port_forwarding_helper"
	| "ssh_helper"
	| "vscode"
	| "vscode_insiders"
	| "web_terminal";

export const DisplayApps: DisplayApp[] = [
	"port_forwarding_helper",
	"ssh_helper",
	"vscode",
	"vscode_insiders",
	"web_terminal",
];

// From codersdk/chats.go
/**
 * DynamicTool describes a client-declared tool definition. On the
 * client side, the Handler callback executes the tool when the LLM
 * invokes it. On the server side, only Name, Description, and
 * InputSchema are used (Handler is not serialized).
 */
export interface DynamicTool {
	readonly name: string;
	readonly description?: string;
	/**
	 * InputSchema's JSON key "input_schema" uses snake_case for
	 * SDK consistency, deviating from the camelCase "inputSchema"
	 * convention used by MCP.
	 */
	readonly input_schema: Record<string, string>;
}

// From codersdk/chats.go
/**
 * EditChatMessageRequest is the request to edit a user message in a chat.
 */
export interface EditChatMessageRequest {
	readonly content: readonly ChatInputPart[];
	/**
	 * ModelConfigID, when set, overrides the model used for the
	 * replacement user message and the assistant turn that follows.
	 * When nil the original message's model is preserved.
	 */
	readonly model_config_id?: string;
	readonly reasoning_effort?: string;
	/**
	 * MCPServerIDs, when set, replaces the chat's MCP server selection
	 * before the replacement turn runs. When nil the current selection
	 * is preserved.
	 */
	readonly mcp_server_ids?: string[];
}

// From codersdk/chats.go
/**
 * EditChatMessageResponse is the response from editing a message in a chat.
 */
export interface EditChatMessageResponse {
	readonly message: ChatMessage;
	/**
	 * Messages holds every user-visible message inserted by the edit, in
	 * insertion order. Hook-generated suffix messages may follow Message,
	 * so clients must upsert the full batch.
	 */
	readonly messages?: readonly ChatMessage[];
	/**
	 * DeletedMessageIDs holds the IDs of previously visible messages the
	 * edit removed, including stale hook notices from the edited turn.
	 * Clients should drop them from local caches.
	 */
	readonly deleted_message_ids?: readonly number[];
	readonly warnings?: readonly string[];
}

// From codersdk/chats.go
/**
 * EditChatQueuedMessageRequest edits a queued message. Omitted fields
 * are left unchanged; a request with no fields is rejected.
 */
export interface EditChatQueuedMessageRequest {
	/**
	 * Content replaces the queued content. An empty array is rejected.
	 */
	readonly content?: readonly ChatInputPart[];
	/**
	 * ModelConfigID and ReasoningEffort require Content; sending either
	 * without it returns 400. Omitted values keep the stored ones.
	 */
	readonly model_config_id?: string;
	readonly reasoning_effort?: string;
	/**
	 * Editing begins (true) or ends (false) an edit of the message. A
	 * chat has at most one message under edit; beginning another ends the
	 * first. While the chat is paused, beginning an edit on another
	 * message returns 409. Ending the edit of a paused chat's head sends
	 * it.
	 */
	readonly editing?: boolean;
}

// From codersdk/groups.go
export interface Group {
	readonly id: string;
	readonly name: string;
	readonly display_name: string;
	readonly organization_id: string;
	readonly members: readonly ReducedUser[];
	/**
	 * How many members are in this group. Shows the total count,
	 * even if the user is not authorized to read group member details.
	 * May be greater than `len(Group.Members)`.
	 */
	readonly total_member_count: number;
	readonly avatar_url: string;
	readonly quota_allowance: number;
	readonly source: GroupSource;
	readonly organization_name: string;
	readonly organization_display_name: string;
}

// From codersdk/groups.go
export type GroupSource = "oidc" | "user";

export const GroupSources: GroupSource[] = ["oidc", "user"];

// From codersdk/workspaceapps.go
export interface Healthcheck {
	/**
	 * URL specifies the endpoint to check for the app health.
	 */
	readonly url: string;
	/**
	 * Interval specifies the seconds between each health check.
	 */
	readonly interval: number;
	/**
	 * Threshold specifies the number of consecutive failed health checks before returning "unhealthy".
	 */
	readonly threshold: number;
}

// From codersdk/chats.go
/**
 * InlineMCPServer is the redacted view of an inline MCP server.
 */
export interface InlineMCPServer {
	readonly id: string;
	readonly slug: string;
	/**
	 * URL is empty unless the chat owner makes the request.
	 */
	readonly url: string;
	readonly has_custom_headers: boolean;
	readonly tool_allow_list: readonly string[];
	readonly tool_deny_list: readonly string[];
	readonly allow_in_subagents: boolean;
	readonly forward_coder_headers: boolean;
	readonly created_at: string;
	readonly updated_at: string;
}

// From codersdk/chats.go
/**
 * InlineMCPServerRequest declares a streamable HTTP MCP server by value on
 * one chat. Headers are never returned. Header values are encrypted at
 * rest when database encryption is configured.
 */
export interface InlineMCPServerRequest {
	readonly slug: string;
	readonly url: string;
	readonly headers?: Record<string, string>;
	readonly tool_allow_list?: readonly string[];
	readonly tool_deny_list?: readonly string[];
	readonly allow_in_subagents?: boolean;
	readonly forward_coder_headers?: boolean;
}

// From codersdk/provisionerdaemons.go
export type JobErrorCode =
	| "INSUFFICIENT_QUOTA"
	| "MISSING_TEMPLATE_PARAMETER"
	| "REQUIRED_TEMPLATE_VARIABLES";

export const JobErrorCodes: JobErrorCode[] = [
	"INSUFFICIENT_QUOTA",
	"MISSING_TEMPLATE_PARAMETER",
	"REQUIRED_TEMPLATE_VARIABLES",
];

// From codersdk/chats.go
/**
 * ListChatsOptions are optional parameters for ListChats.
 */
export interface ListChatsOptions extends Pagination {
	/**
	 * Query supports raw chat search terms. If Query includes a source: term,
	 * Source must be empty.
	 */
	readonly Query: string;
	/**
	 * Source adds a source: term to Query.
	 */
	readonly Source: ChatListSource;
	readonly Labels: Record<string, string>;
	readonly ProjectID: string | null;
}

// From codersdk/apikey.go
export type LoginType =
	| "github"
	| "none"
	| "oauth2_provider_app"
	| "oidc"
	| "password"
	| "token"
	| "";

export const LoginTypes: LoginType[] = [
	"github",
	"none",
	"oauth2_provider_app",
	"oidc",
	"password",
	"token",
	"",
];

// From codersdk/mcp.go
/**
 * MCPServerConfig represents an admin-configured MCP server.
 */
export interface MCPServerConfig {
	readonly id: string;
	readonly organization_id: string;
	readonly display_name: string;
	readonly slug: string;
	readonly description: string;
	readonly icon_url: string;
	readonly transport: string; // "streamable_http" or "sse"
	readonly url: string;
	readonly auth_type: string; // "none", "oauth2", "api_key", "custom_headers", "user_oidc"
	/**
	 * OAuth2 fields (only populated for admins).
	 */
	readonly oauth2_client_id?: string;
	readonly has_oauth2_secret: boolean;
	readonly oauth2_auth_url?: string;
	readonly oauth2_token_url?: string;
	readonly oauth2_revocation_url?: string;
	readonly oauth2_resource?: string;
	readonly oauth2_scopes?: string;
	readonly oauth2_client_registration?: MCPServerOAuth2ClientRegistration;
	/**
	 * API key fields (only populated for admins).
	 */
	readonly api_key_header?: string;
	readonly has_api_key: boolean;
	readonly has_custom_headers: boolean;
	/**
	 * Tool governance.
	 */
	readonly tool_allow_list: readonly string[];
	readonly tool_deny_list: readonly string[];
	/**
	 * Availability policy set by admin.
	 */
	readonly availability: string; // "force_on", "default_on", "default_off"
	readonly enabled: boolean;
	readonly model_intent: boolean;
	readonly allow_in_plan_mode: boolean;
	/**
	 * ForwardCoderHeaders forwards the same Coder identity headers we
	 * send to LLM providers (X-Coder-Owner-Id, X-Coder-Chat-Id, and the
	 * optional X-Coder-Subchat-Id and X-Coder-Workspace-Id) to this
	 * MCP server on every request. Off by default to avoid leaking
	 * chat identity to third-party servers.
	 */
	readonly forward_coder_headers: boolean;
	readonly has_signing_secret: boolean;
	readonly created_at: string;
	readonly updated_at: string;
	/**
	 * Per-user state (populated for non-admin requests).
	 */
	readonly auth_connected: boolean;
}

// From codersdk/mcp.go
/**
 * MCPServerConfigACL is the resolved access control list of an MCP server
 * config.
 */
export interface MCPServerConfigACL {
	readonly users: readonly MCPServerConfigUser[];
	readonly groups: readonly MCPServerConfigGroup[];
}

// From codersdk/mcp.go
/**
 * MCPServerConfigGroup is a group entry in an MCP server config ACL.
 */
export interface MCPServerConfigGroup extends Group {
	readonly role: MCPServerConfigRole;
}

// From codersdk/mcp.go
export type MCPServerConfigRole = "" | "read";

export const MCPServerConfigRoles: MCPServerConfigRole[] = ["", "read"];

// From codersdk/mcp.go
/**
 * MCPServerConfigUser is a user entry in an MCP server config ACL.
 */
export interface MCPServerConfigUser extends MinimalUser {
	readonly role: MCPServerConfigRole;
}

// From codersdk/mcp.go
export type MCPServerOAuth2ClientRegistration = "dynamic" | "manual";

export const MCPServerOAuth2ClientRegistrations: MCPServerOAuth2ClientRegistration[] =
	["dynamic", "manual"];

// From codersdk/mcp.go
/**
 * MCPServerOAuth2DisconnectResponse reports whether the removed token
 * was also revoked at the OAuth provider.
 */
export interface MCPServerOAuth2DisconnectResponse {
	readonly token_revoked: boolean;
	readonly token_revocation_error?: string;
}

// From codersdk/provisionerdaemons.go
/**
 * MatchedProvisioners represents the number of provisioner daemons
 * available to take a job at a specific point in time.
 * Introduced in Coder version 2.18.0.
 */
export interface MatchedProvisioners {
	/**
	 * Count is the number of provisioner daemons that matched the given
	 * tags. If the count is 0, it means no provisioner daemons matched the
	 * requested tags.
	 */
	readonly count: number;
	/**
	 * Available is the number of provisioner daemons that are available to
	 * take jobs. This may be less than the count if some provisioners are
	 * busy or have been stopped.
	 */
	readonly available: number;
	/**
	 * MostRecentlySeen is the most recently seen time of the set of matched
	 * provisioners. If no provisioners matched, this field will be null.
	 */
	readonly most_recently_seen?: string;
}

// From codersdk/chats.go
/**
 * MaxChatFileSizeBytes is the upload-endpoint cap for chat
 * attachments.
 */
export const MaxChatFileSizeBytes = 10485760;

// From codersdk/chats.go
/**
 * MaxChatTitleRunes is the longest title accepted at creation or rename,
 * counted in Unicode code points after trimming.
 */
export const MaxChatTitleRunes = 200;

// From codersdk/chats.go
/**
 * Inline MCP server declaration caps. Clients can validate before sending.
 */
export const MaxInlineMCPServerHeaderNameBytes = 128;

// From codersdk/chats.go
/**
 * Inline MCP server declaration caps. Clients can validate before sending.
 */
export const MaxInlineMCPServerHeaderValueBytes = 8192;

// From codersdk/chats.go
/**
 * Inline MCP server declaration caps. Clients can validate before sending.
 */
export const MaxInlineMCPServerHeaders = 16;

// From codersdk/chats.go
/**
 * Inline MCP server declaration caps. Clients can validate before sending.
 */
export const MaxInlineMCPServerSlugBytes = 32;

// From codersdk/chats.go
/**
 * Inline MCP server declaration caps. Clients can validate before sending.
 */
export const MaxInlineMCPServerToolFilters = 64;

// From codersdk/chats.go
/**
 * Inline MCP server declaration caps. Clients can validate before sending.
 */
export const MaxInlineMCPServerToolNameBytes = 128;

// From codersdk/chats.go
/**
 * Inline MCP server declaration caps. Clients can validate before sending.
 */
export const MaxInlineMCPServerURLBytes = 2048;

// From codersdk/chats.go
/**
 * Inline MCP server declaration caps. Clients can validate before sending.
 */
export const MaxInlineMCPServers = 5;

// From codersdk/chats.go
/**
 * Inline MCP server declaration caps. Clients can validate before sending.
 */
export const MaxInlineMCPServersBytes = 24576;

// From codersdk/users.go
/**
 * MinimalUser is the minimal information needed to identify a user and show
 * them on the UI.
 */
export interface MinimalUser {
	readonly id: string;
	readonly username: string;
	readonly name?: string;
	readonly avatar_url?: string;
}

// From codersdk/chats.go
/**
 * OrganizationChatModelsResponse is the org chat model config collection:
 * the caller-readable configs plus the redacted provider descriptors the
 * authoring page needs.
 */
export interface OrganizationChatModelsResponse {
	readonly models: readonly ChatModel[];
	readonly providers: readonly ChatModelProviderDescriptor[];
	readonly unsupported_providers: readonly ChatUnsupportedProvider[];
}

// From codersdk/chats.go
/**
 * OrganizationChatSystemPromptResponse is the response body for the
 * organization chat system prompt endpoint.
 */
export interface OrganizationChatSystemPromptResponse {
	readonly system_prompt: string;
}

// From codersdk/pagination.go
/**
 * Pagination sets pagination options for the endpoints that support it.
 */
export interface Pagination {
	/**
	 * AfterID returns all or up to Limit results after the given
	 * UUID. This option can be used with or as an alternative to
	 * Offset for better performance. To use it as an alternative,
	 * set AfterID to the last UUID returned by the previous
	 * request.
	 */
	readonly after_id?: string;
	/**
	 * Limit sets the maximum number of users to be returned
	 * in a single page. If the limit is <= 0, there is no limit
	 * and all users are returned.
	 */
	readonly limit?: number;
	/**
	 * Offset is used to indicate which page to return. An offset of 0
	 * returns the first 'limit' number of users.
	 * To get the next page, use offset=<limit>*<page_number>.
	 * Offset is 0 indexed, so the first record sits at offset 0.
	 */
	readonly offset?: number;
}

// From codersdk/chats.go
/**
 * ProposeChatTitleResponse is returned by the propose-title endpoint.
 */
export interface ProposeChatTitleResponse {
	readonly title: string;
}

// From codersdk/provisionerdaemons.go
/**
 * ProvisionerJob describes the job executed by the provisioning daemon.
 */
export interface ProvisionerJob {
	readonly id: string;
	readonly created_at: string;
	readonly started_at?: string;
	readonly completed_at?: string;
	readonly canceled_at?: string;
	readonly error?: string;
	readonly error_code?: JobErrorCode;
	readonly status: ProvisionerJobStatus;
	readonly worker_id?: string;
	readonly worker_name?: string;
	readonly file_id: string;
	readonly tags: Record<string, string>;
	readonly queue_position: number;
	readonly queue_size: number;
	readonly organization_id: string;
	readonly initiator_id: string;
	readonly input: ProvisionerJobInput;
	readonly type: ProvisionerJobType;
	readonly available_workers?: readonly string[];
	readonly metadata: ProvisionerJobMetadata;
	readonly logs_overflowed: boolean;
}

// From codersdk/provisionerdaemons.go
/**
 * ProvisionerJobInput represents the input for the job.
 */
export interface ProvisionerJobInput {
	readonly template_version_id?: string;
	readonly workspace_build_id?: string;
	readonly error?: string;
}

// From codersdk/provisionerdaemons.go
/**
 * ProvisionerJobMetadata contains metadata for the job.
 */
export interface ProvisionerJobMetadata {
	readonly template_version_name: string;
	readonly template_id: string;
	readonly template_name: string;
	readonly template_display_name: string;
	readonly template_icon: string;
	readonly workspace_id?: string;
	readonly workspace_name?: string;
	readonly workspace_build_transition?: WorkspaceTransition;
}

// From codersdk/provisionerdaemons.go
export type ProvisionerJobStatus =
	| "canceled"
	| "canceling"
	| "failed"
	| "pending"
	| "running"
	| "succeeded"
	| "unknown";

export const ProvisionerJobStatuses: ProvisionerJobStatus[] = [
	"canceled",
	"canceling",
	"failed",
	"pending",
	"running",
	"succeeded",
	"unknown",
];

// From codersdk/provisionerdaemons.go
export type ProvisionerJobType =
	| "template_version_dry_run"
	| "template_version_import"
	| "workspace_build";

export const ProvisionerJobTypes: ProvisionerJobType[] = [
	"template_version_dry_run",
	"template_version_import",
	"workspace_build",
];

// From codersdk/users.go
/**
 * ReducedUser omits role and organization information. Roles are deduced from
 * the user's site and organization roles. This requires fetching the user's
 * organizational memberships. Fetching that is more expensive, and not usually
 * required by the frontend.
 */
export interface ReducedUser extends MinimalUser {
	readonly email: string;
	readonly created_at: string;
	readonly updated_at: string;
	readonly last_seen_at?: string;
	readonly status: UserStatus;
	readonly login_type: LoginType;
	readonly is_service_account?: boolean;
	/**
	 * @deprecated this value should be retrieved from
	 * `codersdk.UserPreferenceSettings` instead.
	 */
	readonly theme_preference?: string;
}

// From codersdk/client.go
/**
 * Response represents a generic HTTP response.
 */
export interface Response {
	/**
	 * Message is an actionable message that depicts actions the request took.
	 * These messages should be fully formed sentences with proper punctuation.
	 * Examples:
	 * - "A user has been created."
	 * - "Failed to create a user."
	 */
	readonly message: string;
	/**
	 * Detail is a debug message that provides further insight into why the
	 * action failed. This information can be technical and a regular golang
	 * err.Error() text.
	 * - "database: too many open connections"
	 * - "stat: too many open files"
	 */
	readonly detail?: string;
	/**
	 * Validations are form field-specific friendly error messages. They will be
	 * shown on a form field in the UI. These can also be used to add additional
	 * context if there is a set of errors in the primary 'Message'.
	 */
	readonly validations?: readonly ValidationError[];
}

// From codersdk/workspaces.go
export interface SharedWorkspaceActor {
	readonly id: string;
	readonly actor_type: SharedWorkspaceActorType;
	readonly name: string;
	readonly avatar_url?: string;
	readonly roles: readonly WorkspaceRole[];
}

// From codersdk/workspaces.go
export type SharedWorkspaceActorType = "group" | "user";

export const SharedWorkspaceActorTypes: SharedWorkspaceActorType[] = [
	"group",
	"user",
];

// From codersdk/chats.go
/**
 * StreamChatOptions are optional parameters for StreamChat.
 */
export interface StreamChatOptions {
	/**
	 * AfterID is a message ID that selects the messages the stream sends
	 * when it opens. The server uses it only when SnapshotVersion is unset.
	 * When AfterID is the ID of a non-deleted message in the chat, the
	 * stream sends only the non-deleted messages with a higher ID. When it
	 * is unset or the ID of a deleted message in the chat, the stream sends
	 * every non-deleted message, after a history_reset event if the chat
	 * has a deleted message.
	 */
	readonly AfterID: number | null;
	/**
	 * SnapshotVersion is a snapshot version of the chat. When it is set,
	 * the stream sends what changed at that version or later: each
	 * non-deleted message written, a history_reset event for each edit,
	 * and the queue if it changed. Set it to the highest one received in a
	 * ChatMessagesResponse or a ChatStreamEvent.
	 */
	readonly SnapshotVersion: number;
}

// From codersdk/users.go
export type ThinkingDisplayMode =
	| "always_collapsed"
	| "always_expanded"
	| "auto"
	| "preview";

export const ThinkingDisplayModes: ThinkingDisplayMode[] = [
	"always_collapsed",
	"always_expanded",
	"auto",
	"preview",
];

// From codersdk/chats.go
export interface UpdateChatACL {
	readonly user_roles?: Record<string, ChatRole>;
	readonly group_roles?: Record<string, ChatRole>;
}

// From codersdk/chats.go
/**
 * UpdateChatAutoArchiveDaysRequest is a request to update the chat
 * auto-archive period.
 */
export interface UpdateChatAutoArchiveDaysRequest {
	readonly auto_archive_days: number;
}

// From codersdk/chats.go
/**
 * UpdateChatDebugLoggingAllowUsersRequest is the admin request to
 * toggle whether users may opt into chat debug logging.
 */
export interface UpdateChatDebugLoggingAllowUsersRequest {
	readonly allow_users: boolean;
}

// From codersdk/chats.go
/**
 * UpdateChatDebugRetentionDaysRequest is a request to update the chat
 * debug run retention period.
 */
export interface UpdateChatDebugRetentionDaysRequest {
	readonly debug_retention_days: number;
}

// From codersdk/chats.go
/**
 * UpdateChatModelACLRequest is a sparse update of a chat model ACL. Only the
 * listed principals change. ChatRoleDeleted removes an entry, while an omitted
 * map or principal is unchanged.
 */
export interface UpdateChatModelACLRequest {
	readonly user_roles?: Record<string, ChatRole>;
	readonly group_roles?: Record<string, ChatRole>;
}

// From codersdk/chats.go
/**
 * UpdateChatModelOverrideRequest is the request body for updating the chat
 * model override configuration endpoint.
 */
export interface UpdateChatModelOverrideRequest {
	readonly model_config_id: string;
	readonly reasoning_effort?: string;
}

// From codersdk/chats.go
/**
 * UpdateChatModelRequest updates a ChatModel. Empty Model and DisplayName
 * values preserve the stored values. Nil pointer fields preserve their stored
 * values. This request cannot clear DisplayName.
 */
export interface UpdateChatModelRequest {
	readonly ai_provider_id?: string;
	readonly model?: string;
	readonly display_name?: string;
	readonly enabled?: boolean;
	readonly is_default?: boolean;
	readonly context_limit?: number;
	readonly compression_threshold?: number;
	readonly model_config?: ChatModelCallConfig;
}

// From codersdk/chats.go
/**
 * UpdateChatPersonalModelOverridesAdminSettingsRequest is the request body for
 * updating personal model override admin settings.
 */
export interface UpdateChatPersonalModelOverridesAdminSettingsRequest {
	readonly allow_users: boolean;
}

// From codersdk/chats.go
/**
 * UpdateChatPlanModeInstructionsRequest is the request body for
 * updating the plan mode instructions configuration.
 */
export interface UpdateChatPlanModeInstructionsRequest {
	readonly plan_mode_instructions: string;
}

// From codersdk/chats.go
/**
 * UpdateChatProjectACL changes only the listed principals.
 * ChatProjectRoleDeleted removes an entry.
 */
export interface UpdateChatProjectACL {
	readonly user_roles?: Record<string, ChatProjectRole>;
	readonly group_roles?: Record<string, ChatProjectRole>;
}

// From codersdk/chats.go
/**
 * UpdateChatProjectInstructionsRequest sets a project's instructions. Use
 * DeleteChatProjectInstructions to clear them.
 */
export interface UpdateChatProjectInstructionsRequest {
	readonly instructions: string;
}

// From codersdk/chats.go
/**
 * UpdateChatProjectRequest updates a chat project. Templates are attached
 * and detached one at a time with AttachChatProjectTemplate and
 * DetachChatProjectTemplate, so a caller never replaces attachments they
 * cannot see.
 */
export interface UpdateChatProjectRequest {
	readonly name?: string;
	readonly description?: string;
	readonly icon?: string;
	readonly limit_templates?: boolean;
	/**
	 * DefaultTemplate replaces the project's default template, preset, and
	 * parameters as a whole when set. A zero TemplateID clears them.
	 */
	readonly default_template?: ChatProjectDefaultTemplate;
}

// From codersdk/chats.go
/**
 * UpdateChatRequest is the request to update a chat.
 */
export interface UpdateChatRequest {
	/**
	 * Title, when set, is stored as the user title even when its text is
	 * unchanged, so a generated title never replaces it afterwards. It is
	 * validated like CreateChatRequest.Title.
	 */
	readonly title?: string;
	readonly archived?: boolean;
	readonly workspace_id?: string;
	/**
	 * ProjectID moves a root chat, and with it its subagent chats.
	 * - nil: no change.
	 * - uuid.Nil: remove the chat from its project.
	 * - other: move the chat into that project. The chat's owner must own
	 *   the project or have it shared with them, and the project must be
	 *   in the chat's organization.
	 * The server returns 409 while the chat or a subagent chat is not idle.
	 */
	readonly project_id?: string;
	/**
	 * PinOrder controls the chat's pinned state and position.
	 * - nil: no change to pin state.
	 * - 0: unpin the chat.
	 * - >0 (chat is unpinned): pin the chat, appending it to
	 *   the end of the pinned list. The specific value is
	 *   ignored; the server assigns the next available position.
	 * - >0 (chat is already pinned): move the chat to the
	 *   requested position, shifting neighbors as needed. The
	 *   value is clamped to [1, pinned_count].
	 */
	readonly pin_order?: number;
	readonly labels?: Record<string, string>;
	/**
	 * Read moves the owner's read cursor, which drives HasUnread.
	 * - nil: no change.
	 * - true: mark every existing message as read.
	 * - false: clear the cursor so the chat reads as unread again.
	 *
	 * The cursor is owner-scoped, so only the chat owner may set this.
	 * Opening a chat's stream marks it read, so marking the chat the
	 * owner is currently viewing as unread does not persist.
	 */
	readonly read?: boolean;
	/**
	 * PlanMode switches the chat's persistent plan mode.
	 * nil: no change, ptr to "plan": enable, ptr to "": clear.
	 */
	readonly plan_mode?: ChatPlanMode;
}

// From codersdk/chats.go
/**
 * UpdateChatRetentionDaysRequest is a request to update the chat
 * retention period.
 */
export interface UpdateChatRetentionDaysRequest {
	readonly retention_days: number;
}

// From codersdk/chats.go
/**
 * UpdateChatSystemPromptRequest is the request body for updating the chat
 * system prompt configuration.
 */
export interface UpdateChatSystemPromptRequest {
	readonly system_prompt: string;
	readonly include_default_system_prompt?: boolean;
}

// From codersdk/chats.go
/**
 * UpdateChatWorkspaceTTLRequest is the request to update the chat
 * workspace TTL setting.
 */
export interface UpdateChatWorkspaceTTLRequest {
	/**
	 * WorkspaceTTLMillis is the workspace TTL in milliseconds.
	 * Zero means disabled; the template's own autostop setting applies.
	 */
	readonly workspace_ttl_ms: number;
}

// From codersdk/mcp.go
/**
 * UpdateMCPServerConfigACLRequest is a sparse update of an MCP server
 * config ACL: only the listed principals change, and
 * MCPServerConfigRoleDeleted removes an entry.
 */
export interface UpdateMCPServerConfigACLRequest {
	readonly user_roles?: Record<string, MCPServerConfigRole>;
	readonly group_roles?: Record<string, MCPServerConfigRole>;
}

// From codersdk/mcp.go
/**
 * UpdateMCPServerConfigRequest is the request to update an MCP server config.
 */
export interface UpdateMCPServerConfigRequest {
	readonly display_name?: string;
	readonly slug?: string;
	readonly description?: string;
	readonly icon_url?: string;
	readonly transport?: string;
	readonly url?: string;
	readonly auth_type?: string;
	readonly oauth2_client_id?: string;
	readonly oauth2_client_secret?: string;
	readonly oauth2_auth_url?: string;
	readonly oauth2_token_url?: string;
	/**
	 * OAuth2RevocationURL is validated in the handler because a
	 * validate tag would reject the pointer to "" that clears it.
	 */
	readonly oauth2_revocation_url?: string;
	/**
	 * OAuth2Resource is the RFC 8707 resource indicator. Omit it to keep
	 * the stored value; send "" to clear it.
	 */
	readonly oauth2_resource?: string;
	readonly oauth2_scopes?: string;
	readonly api_key_header?: string;
	readonly api_key_value?: string;
	readonly custom_headers?: Record<string, string>;
	/**
	 * OAuth2ClientRegistration changes how Coder gets the OAuth2 client.
	 * When a request that sets the URL or an auth field omits it, Coder
	 * uses "dynamic" if the resulting config has no client ID, auth URL,
	 * and token URL, and keeps the stored value otherwise. Coder registers
	 * a new client when the config becomes "dynamic" or when the URL of a
	 * "dynamic" config changes. A new client deletes the stored user
	 * tokens. A "dynamic" config ignores empty and unchanged values for
	 * the client ID, client secret, auth URL, and token URL. Other values
	 * fail unless the request also sets "manual".
	 */
	readonly oauth2_client_registration?: MCPServerOAuth2ClientRegistration;
	readonly tool_allow_list?: string[];
	readonly tool_deny_list?: string[];
	readonly availability?: string;
	readonly enabled?: boolean;
	readonly model_intent?: boolean;
	readonly allow_in_plan_mode?: boolean;
	/**
	 * ForwardCoderHeaders, when set, updates whether Coder identity
	 * headers are forwarded on every outgoing MCP request.
	 */
	readonly forward_coder_headers?: boolean;
	/**
	 * SigningSecret replaces the shared signing key. Omit to preserve it;
	 * an empty string clears it. It is never returned.
	 */
	readonly signing_secret?: string;
}

// From codersdk/chats.go
/**
 * UpdateOrganizationChatSystemPromptRequest is the request body for updating
 * an organization's chat system prompt.
 */
export interface UpdateOrganizationChatSystemPromptRequest {
	readonly system_prompt: string;
}

// From codersdk/chats.go
/**
 * UpdateUserChatCompactionThresholdRequest sets a user's per-model
 * chat compaction threshold override.
 */
export interface UpdateUserChatCompactionThresholdRequest {
	readonly threshold_percent: number;
}

// From codersdk/chats.go
/**
 * UpdateUserChatDebugLoggingRequest is the per-user request to
 * opt into or out of chat debug logging.
 */
export interface UpdateUserChatDebugLoggingRequest {
	readonly debug_logging_enabled: boolean;
}

// From codersdk/chats.go
/**
 * UpdateUserChatPersonalModelOverrideRequest is the request body for updating
 * a user personal model override.
 */
export interface UpdateUserChatPersonalModelOverrideRequest {
	readonly mode: ChatPersonalModelOverrideMode;
	readonly model_config_id: string;
	readonly reasoning_effort?: string;
}

// From codersdk/chats.go
/**
 * UploadChatFileResponse is the response from uploading a chat file.
 */
export interface UploadChatFileResponse {
	readonly id: string;
}

// From codersdk/chats.go
/**
 * UploadChatWorkspaceFileResponse describes a file uploaded to a
 * chat's workspace filesystem.
 */
export interface UploadChatWorkspaceFileResponse {
	/**
	 * Path is the absolute path of the file on the workspace.
	 */
	readonly path: string;
	/**
	 * Name is the final basename of the uploaded file.
	 */
	readonly name: string;
	/**
	 * Size is the number of bytes written to the workspace.
	 */
	readonly size: number;
	/**
	 * MediaType is the client-declared content type for display.
	 */
	readonly media_type: string;
	/**
	 * WorkspaceID is the workspace whose filesystem received the
	 * bytes. Message parts referencing this upload must carry it.
	 */
	readonly workspace_id: string;
}

// From codersdk/chats.go
/**
 * UserChatCompactionThreshold is a user's per-model chat compaction
 * threshold override.
 */
export interface UserChatCompactionThreshold {
	readonly model_config_id: string;
	readonly threshold_percent: number;
}

// From codersdk/chats.go
/**
 * UserChatCompactionThresholds wraps the user's per-model chat
 * compaction threshold overrides.
 */
export interface UserChatCompactionThresholds {
	readonly thresholds: readonly UserChatCompactionThreshold[];
}

// From codersdk/chats.go
/**
 * UserChatCustomPrompt is the request and response body for the
 * user chat custom prompt configuration endpoint.
 */
export interface UserChatCustomPrompt {
	readonly custom_prompt: string;
}

// From codersdk/chats.go
/**
 * UserChatDebugLoggingSettings describes whether debug logging is
 * active for the current user and whether the user may control it.
 */
export interface UserChatDebugLoggingSettings {
	readonly debug_logging_enabled: boolean;
	readonly user_toggle_allowed: boolean;
	readonly forced_by_deployment: boolean;
}

// From codersdk/chats.go
/**
 * UserChatPersonalModelOverridesResponse is the response body for user
 * personal model override settings.
 */
export interface UserChatPersonalModelOverridesResponse {
	readonly enabled: boolean;
	readonly root: ChatPersonalModelOverride;
	readonly general: ChatPersonalModelOverride;
	readonly explore: ChatPersonalModelOverride;
	readonly deployment_defaults: ChatPersonalModelOverrideDeploymentDefaults;
}

// From codersdk/chats.go
/**
 * UserChatProviderConfig is a summary of a provider that allows
 * user-supplied keys, as seen from the current user's perspective.
 */
export interface UserChatProviderConfig {
	readonly provider_id: string;
	readonly provider: string;
	readonly display_name: string;
	readonly icon: string;
	readonly enabled: boolean;
	readonly has_user_api_key: boolean;
	readonly has_central_api_key_fallback: boolean;
	readonly byok_enabled: boolean;
}

// From codersdk/users.go
export interface UserPreferenceSettings {
	readonly thinking_display_mode: ThinkingDisplayMode;
	readonly shell_tool_display_mode: AgentDisplayMode;
	readonly code_diff_display_mode: AgentDisplayMode;
	readonly collapse_assistant_steps: boolean;
	readonly agent_chat_send_shortcut: AgentChatSendShortcut;
}

// From codersdk/users.go
export type UserStatus = "active" | "dormant" | "suspended";

// From codersdk/client.go
/**
 * ValidationError represents a scoped error to a user input.
 */
export interface ValidationError {
	readonly field: string;
	readonly detail: string;
}

// From codersdk/workspaces.go
/**
 * Workspace is a deployment of a template. It references a specific
 * version and can be updated.
 */
export interface Workspace {
	readonly id: string;
	readonly created_at: string;
	readonly updated_at: string;
	readonly owner_id: string;
	/**
	 * OwnerName is the username of the owner of the workspace.
	 */
	readonly owner_name: string;
	readonly owner_avatar_url: string;
	readonly organization_id: string;
	readonly organization_name: string;
	readonly template_id: string;
	readonly template_name: string;
	readonly template_display_name: string;
	readonly template_icon: string;
	readonly template_allow_user_cancel_workspace_jobs: boolean;
	readonly template_active_version_id: string;
	readonly template_require_active_version: boolean;
	readonly template_use_classic_parameter_flow: boolean;
	readonly latest_build: WorkspaceBuild;
	readonly latest_app_status: WorkspaceAppStatus | null;
	readonly outdated: boolean;
	readonly name: string;
	readonly autostart_schedule?: string;
	readonly ttl_ms?: number;
	readonly last_used_at: string;
	/**
	 * DeletingAt indicates the time at which the workspace will be permanently deleted.
	 * A workspace is eligible for deletion if it is dormant (a non-nil dormant_at value)
	 * and a value has been specified for time_til_dormant_autodelete on its template.
	 */
	readonly deleting_at: string | null;
	/**
	 * DormantAt being non-nil indicates a workspace that is dormant.
	 * A dormant workspace is no longer accessible must be activated.
	 * It is subject to deletion if it breaches
	 * the duration of the time_til_ field on its template.
	 */
	readonly dormant_at: string | null;
	/**
	 * Health shows the health of the workspace and information about
	 * what is causing an unhealthy status.
	 */
	readonly health: WorkspaceHealth;
	readonly automatic_updates: AutomaticUpdates;
	/**
	 * AllowRenames is the effective rename permission for this workspace,
	 * derived from the template's allow_workspace_renames setting and the
	 * deprecated deployment-wide flag.
	 */
	readonly allow_renames: boolean;
	readonly favorite: boolean;
	readonly next_start_at: string | null;
	/**
	 * IsPrebuild indicates whether the workspace is a prebuilt workspace.
	 * Prebuilt workspaces are owned by the prebuilds system user and have specific behavior,
	 * such as being managed differently from regular workspaces.
	 * Once a prebuilt workspace is claimed by a user, it transitions to a regular workspace,
	 * and IsPrebuild returns false.
	 */
	readonly is_prebuild: boolean;
	readonly shared_with?: readonly SharedWorkspaceActor[];
}

// From codersdk/workspaceagents.go
export interface WorkspaceAgent {
	readonly id: string;
	readonly parent_id: string | null;
	readonly created_at: string;
	readonly updated_at: string;
	readonly first_connected_at?: string;
	readonly last_connected_at?: string;
	readonly disconnected_at?: string;
	readonly started_at?: string;
	readonly ready_at?: string;
	readonly status: WorkspaceAgentStatus;
	readonly lifecycle_state: WorkspaceAgentLifecycle;
	readonly name: string;
	readonly resource_id: string;
	readonly instance_id?: string;
	readonly architecture: string;
	/**
	 * EnvironmentVariables lists the variables set on the agent. Non-empty
	 * values are redacted as "***REDACTED***" because they often hold credentials.
	 */
	readonly environment_variables: Record<string, string>;
	readonly operating_system: string;
	readonly logs_length: number;
	readonly logs_overflowed: boolean;
	readonly directory?: string;
	readonly expanded_directory?: string;
	readonly version: string;
	readonly api_version: string;
	readonly apps: readonly WorkspaceApp[];
	/**
	 * DERPLatency is mapped by region name (e.g. "New York City", "Seattle").
	 */
	readonly latency?: Record<string, DERPRegion>;
	readonly connection_timeout_seconds: number;
	readonly troubleshooting_url: string;
	readonly subsystems: readonly AgentSubsystem[];
	readonly health: WorkspaceAgentHealth; // Health reports the health of the agent.
	readonly display_apps: readonly DisplayApp[];
	readonly log_sources: readonly WorkspaceAgentLogSource[];
	readonly scripts: readonly WorkspaceAgentScript[];
	/**
	 * Metadata is only populated on the workspaces list endpoint when the
	 * request opts in with the include_agent_metadata search key, and it
	 * only carries the requested keys. The description's script is always
	 * empty here: it can be long, and list consumers want values.
	 */
	readonly metadata?: readonly WorkspaceAgentMetadata[];
	/**
	 * StartupScriptBehavior is a legacy field that is deprecated in favor
	 * of the `coder_script` resource. It's only referenced by old clients.
	 * @deprecated Remove in the future!
	 */
	readonly startup_script_behavior: WorkspaceAgentStartupScriptBehavior;
}

// From codersdk/workspaceagents.go
export interface WorkspaceAgentHealth {
	readonly healthy: boolean; // Healthy is true if the agent is healthy.
	readonly reason?: string; // Reason is a human-readable explanation of the agent's health. It is empty if Healthy is true.
}

// From codersdk/workspaceagents.go
export type WorkspaceAgentLifecycle =
	| "created"
	| "off"
	| "ready"
	| "shutdown_error"
	| "shutdown_timeout"
	| "shutting_down"
	| "start_error"
	| "start_timeout"
	| "starting";

export const WorkspaceAgentLifecycles: WorkspaceAgentLifecycle[] = [
	"created",
	"off",
	"ready",
	"shutdown_error",
	"shutdown_timeout",
	"shutting_down",
	"start_error",
	"start_timeout",
	"starting",
];

// From codersdk/workspaceagents.go
export interface WorkspaceAgentLogSource {
	readonly workspace_agent_id: string;
	readonly id: string;
	readonly created_at: string;
	readonly display_name: string;
	readonly icon: string;
}

// From codersdk/workspaceagents.go
export interface WorkspaceAgentMetadata {
	readonly result: WorkspaceAgentMetadataResult;
	readonly description: WorkspaceAgentMetadataDescription;
}

// From codersdk/workspaceagents.go
/**
 * WorkspaceAgentMetadataDescription is a description of dynamic metadata the agent should report
 * back to coderd. It is provided via the `metadata` list in the `coder_agent`
 * block.
 */
export interface WorkspaceAgentMetadataDescription {
	readonly display_name: string;
	readonly key: string;
	readonly script: string;
	readonly interval: number;
	readonly timeout: number;
}

// From codersdk/workspaceagents.go
export interface WorkspaceAgentMetadataResult {
	readonly collected_at: string;
	/**
	 * Age is the number of seconds since the metadata was collected.
	 * It is provided in addition to CollectedAt to protect against clock skew.
	 */
	readonly age: number;
	readonly value: string;
	readonly error: string;
}

// From codersdk/workspaceagents.go
export interface WorkspaceAgentScript {
	readonly id: string;
	readonly log_source_id: string;
	readonly log_path: string;
	readonly script: string;
	readonly cron: string;
	readonly run_on_start: boolean;
	readonly run_on_stop: boolean;
	readonly start_blocks_login: boolean;
	readonly timeout: number;
	readonly display_name: string;
	/**
	 * ResourceAddress is the full Terraform address of the coder_script
	 * resource, for example "module.git_clone.coder_script.clone". It is
	 * empty for scripts that are not coder_script resources.
	 */
	readonly resource_address: string;
	/**
	 * Dependencies lists the scripts this one waits for, as the
	 * provisioner resolved them. It is omitted when empty.
	 */
	readonly dependencies?: readonly WorkspaceAgentScriptDependency[];
	readonly exit_code?: number;
	readonly status?: WorkspaceAgentScriptStatus;
}

// From codersdk/workspaceagents.go
/**
 * WorkspaceAgentScriptDependency names a prerequisite script and the
 * outcome it must reach.
 */
export interface WorkspaceAgentScriptDependency {
	readonly prerequisite_resource_address: string;
	readonly requirement: WorkspaceAgentScriptDependencyRequirement;
}

// From codersdk/workspaceagents.go
export type WorkspaceAgentScriptDependencyRequirement =
	| "completion"
	| "success";

export const WorkspaceAgentScriptDependencyRequirements: WorkspaceAgentScriptDependencyRequirement[] =
	["completion", "success"];

// From codersdk/workspaceagents.go
export type WorkspaceAgentScriptStatus =
	| "canceled"
	| "exit_failure"
	| "ok"
	| "pipes_left_open"
	| "skipped"
	| "timed_out";

export const WorkspaceAgentScriptStatuses: WorkspaceAgentScriptStatus[] = [
	"canceled",
	"exit_failure",
	"ok",
	"pipes_left_open",
	"skipped",
	"timed_out",
];

// From codersdk/workspaceagents.go
export type WorkspaceAgentStartupScriptBehavior = "blocking" | "non-blocking";

export const WorkspaceAgentStartupScriptBehaviors: WorkspaceAgentStartupScriptBehavior[] =
	["blocking", "non-blocking"];

// From codersdk/workspaceagents.go
export type WorkspaceAgentStatus =
	| "connected"
	| "connecting"
	| "disconnected"
	| "timeout";

export const WorkspaceAgentStatuses: WorkspaceAgentStatus[] = [
	"connected",
	"connecting",
	"disconnected",
	"timeout",
];

// From codersdk/workspaceapps.go
export interface WorkspaceApp {
	readonly id: string;
	/**
	 * URL is the address being proxied to inside the workspace.
	 * If external is specified, this will be opened on the client.
	 */
	readonly url?: string;
	/**
	 * External specifies whether the URL should be opened externally on
	 * the client or not.
	 */
	readonly external: boolean;
	/**
	 * Slug is a unique identifier within the agent.
	 */
	readonly slug: string;
	/**
	 * DisplayName is a friendly name for the app.
	 */
	readonly display_name?: string;
	readonly command?: string;
	/**
	 * Icon is a relative path or external URL that specifies
	 * an icon to be displayed in the dashboard.
	 */
	readonly icon?: string;
	/**
	 * Subdomain denotes whether the app should be accessed via a path on the
	 * `coder server` or via a hostname-based dev URL. If this is set to true
	 * and there is no app wildcard configured on the server, the app will not
	 * be accessible in the UI.
	 */
	readonly subdomain: boolean;
	/**
	 * SubdomainName is the application domain exposed on the `coder server`.
	 */
	readonly subdomain_name?: string;
	readonly sharing_level: WorkspaceAppSharingLevel;
	/**
	 * Healthcheck specifies the configuration for checking app health.
	 */
	readonly healthcheck?: Healthcheck;
	readonly health: WorkspaceAppHealth;
	readonly group?: string;
	readonly hidden: boolean;
	readonly open_in: WorkspaceAppOpenIn;
	/**
	 * Tooltip is an optional markdown supported field that is displayed
	 * when hovering over workspace apps in the UI.
	 */
	readonly tooltip?: string;
	/**
	 * Statuses is a list of statuses for the app.
	 */
	readonly statuses: readonly WorkspaceAppStatus[];
}

// From codersdk/workspaceapps.go
export type WorkspaceAppHealth =
	| "disabled"
	| "healthy"
	| "initializing"
	| "unhealthy";

export const WorkspaceAppHealths: WorkspaceAppHealth[] = [
	"disabled",
	"healthy",
	"initializing",
	"unhealthy",
];

// From codersdk/workspaceapps.go
export type WorkspaceAppOpenIn = "slim-window" | "tab";

export const WorkspaceAppOpenIns: WorkspaceAppOpenIn[] = ["slim-window", "tab"];

// From codersdk/workspaceapps.go
export type WorkspaceAppSharingLevel =
	| "authenticated"
	| "organization"
	| "owner"
	| "public";

export const WorkspaceAppSharingLevels: WorkspaceAppSharingLevel[] = [
	"authenticated",
	"organization",
	"owner",
	"public",
];

// From codersdk/workspaceapps.go
export interface WorkspaceAppStatus {
	readonly id: string;
	readonly created_at: string;
	readonly workspace_id: string;
	readonly agent_id: string;
	readonly app_id: string;
	readonly state: WorkspaceAppStatusState;
	readonly message: string;
	/**
	 * URI is the URI of the resource that the status is for.
	 * e.g. https://github.com/org/repo/pull/123
	 * e.g. file:///path/to/file
	 */
	readonly uri: string;
	/**
	 * @deprecated This field is unused and will be removed in a future version.
	 * Icon is an external URL to an icon that will be rendered in the UI.
	 */
	readonly icon: string;
	/**
	 * @deprecated This field is unused and will be removed in a future version.
	 * NeedsUserAttention specifies whether the status needs user attention.
	 */
	readonly needs_user_attention: boolean;
}

// From codersdk/workspaceapps.go
export type WorkspaceAppStatusState =
	| "complete"
	| "failure"
	| "idle"
	| "working";

export const WorkspaceAppStatusStates: WorkspaceAppStatusState[] = [
	"complete",
	"failure",
	"idle",
	"working",
];

// From codersdk/workspacebuilds.go
/**
 * WorkspaceBuild is an at-point representation of a workspace state.
 * BuildNumbers start at 1 and increase by 1 for each subsequent build
 */
export interface WorkspaceBuild {
	readonly id: string;
	readonly created_at: string;
	readonly updated_at: string;
	readonly workspace_id: string;
	readonly workspace_name: string;
	readonly workspace_owner_id: string;
	/**
	 * WorkspaceOwnerName is the username of the owner of the workspace.
	 */
	readonly workspace_owner_name: string;
	readonly workspace_owner_avatar_url?: string;
	readonly template_version_id: string;
	readonly template_version_name: string;
	readonly build_number: number;
	readonly transition: WorkspaceTransition;
	readonly initiator_id: string;
	readonly initiator_name: string;
	readonly job: ProvisionerJob;
	readonly reason: BuildReason;
	readonly resources: readonly WorkspaceResource[];
	readonly deadline?: string;
	readonly max_deadline?: string;
	readonly status: WorkspaceStatus;
	readonly daily_cost: number;
	readonly matched_provisioners?: MatchedProvisioners;
	readonly template_version_preset_id: string | null;
	readonly has_external_agent?: boolean;
}

// From codersdk/workspaces.go
export interface WorkspaceHealth {
	readonly healthy: boolean; // Healthy is true if the workspace is healthy.
	readonly failing_agents: readonly string[]; // FailingAgents lists the IDs of the agents that are failing, if any.
}

// From codersdk/workspacebuilds.go
/**
 * WorkspaceResource describes resources used to create a workspace, for instance:
 * containers, images, volumes.
 */
export interface WorkspaceResource {
	readonly id: string;
	readonly created_at: string;
	readonly job_id: string;
	readonly workspace_transition: WorkspaceTransition;
	readonly type: string;
	readonly name: string;
	readonly hide: boolean;
	readonly icon: string;
	readonly agents?: readonly WorkspaceAgent[];
	readonly metadata?: readonly WorkspaceResourceMetadata[];
	readonly daily_cost: number;
}

// From codersdk/workspacebuilds.go
/**
 * WorkspaceResourceMetadata annotates the workspace resource with custom key-value pairs.
 */
export interface WorkspaceResourceMetadata {
	readonly key: string;
	readonly value: string;
	readonly sensitive: boolean;
}

// From codersdk/workspaces.go
export type WorkspaceRole = "admin" | "" | "use";

export const WorkspaceRoles: WorkspaceRole[] = ["admin", "", "use"];

// From codersdk/workspacebuilds.go
export type WorkspaceStatus =
	| "canceled"
	| "canceling"
	| "deleted"
	| "deleting"
	| "failed"
	| "pending"
	| "running"
	| "starting"
	| "stopped"
	| "stopping";

export const WorkspaceStatuses: WorkspaceStatus[] = [
	"canceled",
	"canceling",
	"deleted",
	"deleting",
	"failed",
	"pending",
	"running",
	"starting",
	"stopped",
	"stopping",
];

// From codersdk/workspacebuilds.go
export type WorkspaceTransition = "delete" | "start" | "stop";

export const WorkspaceTransitions: WorkspaceTransition[] = [
	"delete",
	"start",
	"stop",
];

