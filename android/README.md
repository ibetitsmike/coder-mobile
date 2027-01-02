# Coder Agents for Android

This is the native Kotlin and Jetpack Compose client. It runs on Android 13
(API 33) or later. It builds independently of the iOS app.

## Try it offline

Choose **Try a demo** on Welcome to explore sample chats, send a message,
review a diff, or restart a workspace. Replies are scripted and commands do
not run. The Demo badge identifies the sample account. **Settings > Exit Demo**
returns to Welcome. A new demo starts with the original samples.

The demo does not sign in, save credentials, register device alerts or
configure the app lock. Deployment pages and file uploads require a real
deployment. The sample data comes from `shared/demo/assets/demo/`.

## Connect to a deployment

Enter the deployment’s canonical host or
paste an HTTPS dashboard URL. After a short pause the app checks the origin's
build information and OAuth metadata. It does not follow redirects or send
the pasted path, query, or fragment. The app uses the same version policy as
iOS: Coder v2.40.0 or newer, or a development build. Browser sign-in
needs the OAuth provider and dynamic client registration to be enabled.

Before you enter an address, the page lists the last five deployments you
signed out of on this device. Tap one to use its address, or remove it from
the list. When a check fails, the page says what to check and shows the last
request with its result. **Copy details** copies them for a bug report. They
hold the address and versions, and no token.

Select **Continue in browser** to register a public client and sign in
through the system browser with PKCE. OAuth requests stay on the HTTPS
origin you entered. If a proxy or tunnel exposes a deployment that advertises
its issuer and all OAuth endpoints on one loopback origin, Android uses their
paths on the entered origin instead. It rejects mixed origins. Android
Keystore protects the key used to encrypt registrations and saved sessions.

**Use a Session Token** is the backup, also for a deployment without OAuth.
Open the token page, copy the token and paste it. Signing out revokes it.

The bar at the bottom of a phone, or at the side of a wide window, has **Agents**,
**Projects**, **Automations** and **Workspaces**. Automations shows only when the deployment has automations. Your
picture at the top opens a panel with your usage,
notifications, **Settings** and sign out. An orange mark on it says that AI
spend or the workspace quota is near its limit.

Above the bar, a round button creates: a chat, a project, an automation or a
workspace, depending on the page. The number on **Agents** says how many chats
need you.

Tap the deployment in that panel or **Settings > Switch deployment** to see
saved deployments. Choose **Add Deployment** to connect to another one,
**Edit** to start with a saved address, or **Remove** to sign out of a
deployment that is not open. Changing the origin requires
its own sign-in and keeps the old deployment. One account per HTTPS origin
can be saved. Only the selected deployment is active. Switching closes its
chats and discards drafts without signing you out. Signing out
revokes only the selected account. Use **Switch deployment** on Welcome to
return to another saved account.

If the session of the open deployment ends, the app names the deployment and
offers **Sign In Again** and **Switch Deployment**.

After sign-in, choose notification categories and an optional app lock.
Android handles authentication on return to the app. **Settings > Notifications**
controls device alerts and links to the deployment's notification settings.
In **Settings**, change the app lock, theme or active account, or sign out.
However a session ends, the app deletes what it kept for that account except its
settings (`DECISIONS.md` P98).
Blocked notification categories open Android settings. Foreground alerts do not require background checks.

**Keep chats on this phone** is on by default for each account. The chats you
open are saved encrypted, so they open at once and stay readable when the
connection drops. The app keeps up to 100 chats and 50 MB for each account, and
deletes a copy 30 days after the server last confirmed it. Turning the setting
off or signing out deletes them at once. The demo saves nothing. The first page
of your chats and your own workspaces are saved too. For workspaces the app
saves only what it shows, never environment variables, scripts or metadata.

**Without a connection** the app shows what it saved and how old it is. A chat
that was running says **Was working**. A chat without a copy says **Not saved on
this phone**. You can still write a draft in a saved chat or in **New chat**,
but sending it is off, and so are the chat and workspace actions that need the
server. Search, filters, archived chats and older messages need a connection.
Nothing is queued to run later.

**Completion sound** is off by default. While the app is open, it plays when an
agent finishes a turn in a chat that is not on screen. It follows silent mode,
and stays quiet when a notification already makes a sound.

**Background checks** run every 15 minutes for each account you set up. Choose
15, 30, 60 or 120 minutes or **Off** for each saved account in **Settings >
Notifications**. An account from before this default keeps what it had. Changing
the interval does not request notification permission. Checks use some battery,
and Android may delay or skip them.
With network access and notifications allowed, the app compares recent
owned chats and workspace builds against a quiet first snapshot. A turn that
began and ended since the last check alerts when its chat was read before and is
unread now. A check also finds new messages from an agent, and a question that a
working agent asked without stopping. Live progress is a
foreground feature: two seconds after the app leaves the screen, the
notification of a working agent changes to **Was working at 14:32**. The app
does not use a push relay or hold a background socket open.

**Buttons on notifications** (Stop, the answers, Reply and Retry) also work when
Android has ended the app's process. Alerts from a check have the answers, Reply
and Retry too. The app checks first that the agent still works, that the same
question is still open, or that the failed build is still the latest. When
nothing went out, the notification stays and says so.

Checks leave the selected deployment alone. Tapping a background alert
switches to its account, just like selecting that deployment, and respects
app lock. Signing out stops that account's checks and clears its alerts.

Tap **Notifications** behind your picture to see
the deployment's **Inbox**. The number there
counts unread notifications, not unread chats. Mark individual notifications
or all of them as read, open actions in a browser, or load older notifications.
The inbox receives live updates while the app is open. After a lost connection
it reads the newest page again, and a notice shows only after 30 seconds without
one. Startup logs do the same and go on after the last line.
A message that an agent sends you also gives a notification when **An agent
needs you** is on, and a tap on it opens the inbox.

Open **Settings > General** to edit personal instructions, choose how to
show thinking, shell output and diffs, or change the hardware keyboard
shortcut. These preferences sync with the deployment.
Tap the information icons for details about each display option.
**Settings > What's new** lists every entry by date, including in the demo.
**Settings > Send feedback** lets you write to the app's feedback address,
optionally attach a screenshot, and continue in your mail app; builds without
an address hide it.
**Settings > Manage agents** opens the deployment's agent settings in the
browser for people who may change them.

**Settings > Workspace schedule** sets when new workspaces start and stop
automatically. Its row is under **User** and is hidden when the server answers
404. Edits save after 1 second, or at once when the page closes or the app goes
to the background. **Scope** can also apply the schedule to existing workspaces,
except the excluded ones.

In a wide window, drag the handle between two panes to resize them, and
double-tap it to go back to the default width. The app remembers the widths on
this device. When a fold separates the panes, they keep to the fold.

The bar at the side is a menu with the places, which its X closes and the button with
three lines opens again. A place changes only the list, and what is open on the right stays
until you tap something in a list. The column at the right has your picture, the workspace
of the open chat, **Share**, and the button that creates a chat, project, automation or
workspace.

On a tablet or an open foldable, hold a chat or a workspace in its list and
choose **Open in new window**. The same choice later goes back to that window.
Each window has its own selection, filters, new chat and workspace terminal. A
chat that two windows show has one stream and one draft, and its panel opens in
both. A terminal or preview in that panel shows in one window at a time.
**Show here** moves it. The app lock asks in each window you return to. The extra
windows close when you sign out, switch deployment or leave the demo.

On a tablet, foldable or Chromebook with a keyboard, these shortcuts work.
Android also lists them: press **Meta-/**.

- **Ctrl-K** searches across chats and workspaces. The arrow keys pick a result and Enter opens it. In a wide window, **Search or jump to** in the open search field of a list does the same.
- **Ctrl-F** searches the current list.
- **Ctrl-N** starts a chat.
- **Ctrl-1**, **Ctrl-2**, **Ctrl-3** and **Ctrl-4** switch to Agents, Projects, Automations and Workspaces, in the order of the bar. Where a deployment has no automations, 3 does nothing and 4 stays Workspaces. **Ctrl-Comma** opens Settings.
- **Ctrl-Tab** and **Ctrl-Shift-Tab** open the next and the previous chat of the list, with the subagents it shows.
- **Ctrl-Up** and **Ctrl-Down** jump to the top of a chat and to its latest message. In a text field they move the cursor.
- **Ctrl-Alt-S** hides or shows the list beside a chat. Without the list, a button with the unread count brings it back.
- **Ctrl-Alt-I** opens or closes a chat's panel. **Ctrl-Period** stops the agent.
- **Ctrl-Left bracket** goes back one page in a wide window, when a page lies over another one. It ends full size first and leaves the panel open. It does nothing while the instructions, skills or access of a project are open.
- **Escape** takes one step in a wide window: it ends typing, then full size, then closes the panel. It also leads back from a workspace, a project and an automation, but never from a chat.
- **Space** and **Shift-Space** page down and up when the messages of a chat have the focus. In a wide window Escape moves it there, from the message field too.

Under a sheet or a dialog these keys do nothing.

A terminal sends the Ctrl keys to its shell. Hold Shift too for the app's
shortcut there, such as **Ctrl-Shift-K**.

In a chat, tap a work summary to see the agent's steps and their output. While
the agent works, the summary lists its newest three steps.
A single tool gets one line. Longer runs highlight up to two items,
such as an edit or a failed command. The header counts model steps, while the totals count tool calls. A step can run several commands.
Retried failures still count in the total. Canceled commands do not.

The arrows below your messages jump to your previous or next message, and
load earlier messages when needed.

In **Settings > Skills**, tap a personal skill to edit its `SKILL.md` or
choose **Add skill** to paste or import a file. Use the switches to control
which skills are available to agents. **Agents can use it automatically** in the
editor follows the file's `disable-model-invocation`; when off, the list shows
**Manual only**. Organization skills are read-only;
your organization can allow you to turn them off for your own chats. The
row menu downloads one skill. **Export all** saves a ZIP for the section.

In **Settings > Compaction**, tap the model to open the same searchable
list as in chat. Search by provider or model name and select a result to
return to its threshold. Enter a whole percentage from 0 to 100.
**Effective** reflects the organization override when it
applies. Setting 100 disables the model's own trigger, not the organization's.
Use **Reset to default** to remove a saved threshold.

**Settings > Automations** appears when your deployment has the
`chat-automations` experiment. It lists the scheduled and event automations you
can see, with the next run and how the last one ended. Search, or filter by
state, owner and organization. Tap an automation for its schedule, target and
prompt, and to open the chat of its last run. Times are in the schedule's time
zone. Tap the plus, or the button in an empty unfiltered list, to create an
automation when you have permission. Open an automation and tap More actions to
edit it, run it now, pause or resume it, or delete it. The demo has none.

Use **Settings > MCP connections** to see the servers your organization
provides. **Connect** opens the provider sign-in in a browser tab. Return to
the app to check the status. **Disconnect** removes your credentials for
that server from Coder after confirmation.

**Settings > Workspace proxy** appears on a deployment with workspace proxies.
It lists them with their health and latency. Workspace apps, forwarded ports and
terminals go through the one you pick, remembered for each account. Until you
pick one, the app uses the fastest. While your pick is unhealthy, the primary
region stands in.

**Settings > Usage** shows your AI spend for the current period and your
workspace quota. The row appears only while there is something to show. People
in more than one organization choose whose spend to see.

Use **Settings > Secrets (API keys)** to store a personal API key per
provider. The field is masked, the saved key is never shown again, and a
model unlocked by your key can be picked without a restart.

Use **Settings > Agents** to pick your own model and effort for new root
agents, general subagents and Explore subagents, per organization. The row
shows while an administrator allows personal overrides.

Settings rows with an external arrow open the dashboard in a browser tab.

Tap a notification to open its chat. Android 16 can promote an ongoing turn
to a Live Update. On earlier versions, look for progress in the notification
shade. When a provider labels live commentary in the open conversation,
the notification shows that step instead of generic progress. You can stop
a running turn or answer a single agent question with a choice or a text
reply. A question that does not stop the agent alerts
while it still works, and its alert stays when the turn ends. These actions
require the same signed-in session and a fresh check of the turn. With app lock enabled, notifications hide chat
details and require opening the app to act.

In the chat list, use the search and filter icons at the top.
A blue dot is a chat with something new, a check mark one that is done. The line
below the title has the project, the pull request with its changed lines, and the
last message. **Needs you** in orange is a chat that waits for your answer.
The list always shows all chats, and **Projects** in the bar has the projects.
Scroll to load older pages, expand subagents and pull to refresh. The foreground
watch updates rows and reloads the pages you viewed after a reconnect. Search uses
the deployment's search endpoint and shows up to 50 matches, including chats
outside the current page. The filters of the list also apply to a search. Search is not limited to active chats you created.

Choose **Projects** in the bar to browse projects. Each row shows
your own activity in the project and opens its page with the project's chats;
you can pin favorites to the top of the list and start a new chat that keeps
the project and its organization locked. On the page, chats load page by page
with a Retry when a page fails, and a long press opens the chat's action sheet.
Where the deployment prices chats, TalkBack also says the cost of a row.

**New project** in the same menu, or the plus button under **Manage projects**,
creates a project with a name, description, organization and icon. Pick the
icon from emoji and the deployment's icons. With permission, edit or delete a
project from its menu. Deleting asks for its name and keeps its chats.

The project page has a **Setup** card. **Instructions** holds the text every
chat in the project receives. **Project skills** lists the project's skills:
add one by hand or from a `SKILL.md` file, edit it, delete it, or turn it on
and off. A skill can also show as an action in the composer menu of the
project's chats. **Manage access** adds people and groups as members or admins
and changes or removes their role. Without permission, the same rows are read
only. Unsaved edits survive rotation, and leaving asks before discarding them.

The filter sheet picks the pull request and chat statuses, the source, unread
chats and the archive view, and can group the list by date or chat status.
The list stays filtered as chats change and refetches when an
event can move a row in or out of the current filters.

Long press a chat for its actions. On a parent row, choose **Show subagents**
or **Hide subagents** without leaving the conversation. Opening an agent
from a tool card expands its parent in the list.

Owners can pin, rename, move to a project, mark read or unread, or archive
when the chat and its subagents permit it. A pinned chat offers **Move up**
and **Move down** in the sheet and as row actions for TalkBack. They hide at
the ends of the pinned list and while a search, a project or a result filter
narrows it.
In the chat list, swipe a chat toward the start for **Archive** and **Pin**, or
toward the end to mark it read or unread. A swipe across most of the row runs
the outer action at once.

**Archive & delete workspace** archives a chat and then deletes its workspace.
You type the workspace name first, unless the workspace was created for the
chat. If the delete fails, the chat stays archived and a notice says so.
Search can find archived chats to unarchive. To request a suggested title,
choose **Rename**, then **Generate**. Nothing changes until you tap **Save**.
Copy the chat ID or branch and open linked pull requests from the same sheet.
Use **More actions** in an open conversation to manage it without leaving.
Owners can also **Share** a chat with people or groups in its organization.
The share sheet lists who already has access, adds or removes readers, and
copies a browser link; a shared chat shows a people icon in the list.

Tap a chat or subagent to read the conversation. Opening a conversation
marks it read on the deployment. Scroll up to load earlier messages, expand
reasoning or tool output, and use the down arrow to return to the latest
message. The conversation follows new replies until you scroll up. Sending a
message returns you to the latest turn. The stream closes when you leave the
chat. On reconnect, it resumes from the last applied snapshot.

The newest answer shows when it was finished. For an earlier one, hold the
buttons under your message.

Use **Copy message** to copy the original Markdown without reasoning or
citation labels. Messages with attached files have no **Copy message**
button. **Copy code** copies just one block, without the Markdown fences
or trailing whitespace. Task checkboxes are read-only.

Live replies and reasoning appear gradually between network updates. With
animations disabled or touch exploration enabled, the app shows each update
as it arrives. The finished message always appears in full.

While a response streams, the app uses the same remend version as the
web client to display unfinished Markdown. A partial link label is not
clickable. This only affects the preview, not saved messages or copying.
If the isolated JavaScript service is unavailable, or the part that can still
change exceeds 16,384 UTF-16 units, the preview uses the normal Markdown
parser alone.

Code blocks and expanded **Read** tools support two-axis scrolling and
local syntax highlighting. Source is passed as data to the bundled Shiki
highlighter in Android's isolated JavaScript service. The app does not
execute your code or send it to a highlighting service. If the runtime or
grammar is unavailable, or a block exceeds the highlighting budget, you
can still read and copy the plain text.

A `mermaid` code fence becomes a diagram once the fence closes or the
message is stored. Tap a diagram for a larger view. An offscreen Android
WebView renders it locally with network access disabled. Diagram links
are not interactive. Image nodes are rejected. If a chart cannot render,
exceeds 50,000 UTF-16 units or takes over ten seconds, the source remains
available to read and copy. Up to four diagrams per Markdown block receive
previews; additional diagrams stay as code.

Markdown images on other HTTPS origins wait for you to tap **Load**. Loading
an external image reveals your IP address to that host. The app does not
send your session credentials or follow redirects for Markdown images.
Profile pictures and the icons of MCP servers and projects load without
asking, also from other hosts, as on the web (`DECISIONS.md` P44). File
attachments use the signed-in deployment instead.

Expand a tool search to see the tools it found, each with its server's icon
and description. Tap a long description to read all of it.

Expand a web search to see its queries and found pages. **Sources** on a
completed answer lists its citations separately. Web links, including bare
HTTP, HTTPS and `www.` addresses in prose, open in the browser. Email
addresses and URLs with credentials stay plain text.
When the chat is bound to a known workspace agent and the workspace proxy in
use provides a wildcard host, local HTTP and HTTPS links in chat messages use
the workspace's forwarded port. This includes links to `localhost`,
`127.0.0.1` and `0.0.0.0`. Image consent applies to the forwarded destination.
Other URL schemes stay readable as text. The app does not fetch third-party
icons for links in your conversations.

Expand a workspace creation, start or stop in a conversation to inspect its
build log. Creation and start can also show the bound agent's startup log.
Scroll back inside a log to pause following new lines, then scroll to the
bottom to resume. **View workspace** on a creation result opens the dashboard.

At 600 dp and wider, the places are in a menu at the side. Select a chat to read
it next to the list. **Open panel** replaces the list with Git, not the
conversation. Use **Show chat list** or **Close panel** to switch back.
The panes split at a separating fold when there is room. In medium windows
the keyboard temporarily hides the other pane if less than 360 dp would
remain for the conversation.

Use **Open panel** in a chat to see its overview: the summary, cost,
workspace, repositories, branches, subagents, attachments and automations.
The **Automations** section lists the automations that send prompts to the chat
and the one that created it, and opens their Settings page. Each row opens
what it names. Hold a pull request to open it in the browser or copy its link.
Tap a section's heading to collapse it, which the app remembers
for each chat. Branches start collapsed. The button beside a heading moves the
section up or down, and the order is saved to your account.
When attachments come from more than one source, the filter beside their heading
lists only yours, your team's or the agent's.
The **Git** tab lists tracked branches, pull requests and
working changes from a connected workspace. A chat reopens on the tab you used
last. Tap a file to read its diff or
open it directly from a file edit card. Changed words stand out within
their lines. Where the diff is at least 600 dp wide, **Show both sides** puts
the old and the new lines next to each other, and the app remembers the choice.
In your own chat, tap a source line
or hold and drag across lines to comment. **Add to chat** puts the selection
and note in your draft. **Commit** adds a request for the agent to commit and
push. Neither action sends a message. Review the draft before tapping Send.

The overview puts current work first (`DECISIONS.md` P74): subagents that
need you or still work, and the open pull request of the chat's own branch.
While the workspace's agent is away, repositories stay as "Last known
repository", without a branch or changes. Pictures show as a gallery above the
other files. When the files come from more than one source, each one says who
added it.

When Coder cannot read a diff because the chat owner's Git sign-in is missing or
was revoked, the **Git** tab says so. The owner can choose **Log in with** the
provider, which opens the deployment's page in the browser. The diff loads again
on return to the app.

The **Terminal** tab opens shells in the chat's workspace. Each chat keeps its
own terminal tabs. Hold a tab to close it. A stopped workspace can be started
there. **Add panel** (the plus button on a phone) opens a new terminal, the
workspace's apps and its listening ports. Apps and ports open in the browser,
and an app that runs a command opens in a terminal tab.

Tap the workspace name below the chat's title for the workspace's apps, ports
and terminal, its SSH command and its page. **Open ports** also manages port
sharing. In a chat you own, **Detach workspace** removes the workspace from the
chat and keeps the messages.

On deployments with the `open-preview` experiment, **Open preview** on the
agent's preview card shows the page in the **Preview** tab. Only the workspace's
owner can open it. The page has its own cookies and storage, apart from the app
and from your other accounts. Signing out removes them. An upload field on the
page opens the system file picker, and the page gets only the files you pick.
When the agent publishes a preview while the chat is on screen, it opens by
itself beside the chat on a tablet or wide window, never on a phone. A preview
that was published while the app was away or reconnecting does not open. While
the keyboard is in the panel, a new preview is added behind the current tab.
While a file preview is on screen, it loads again by itself when its files change.
**Auto-refresh** is on for each new tab. The switch stops and starts that watch,
and reports partial folders or a reconnecting connection. It appears once the
server is watching the preview; a port preview has no switch.

In a chat you own, type a message and tap Send. The software keyboard’s Return
key adds a line. While the agent works, tap Send to steer the current turn or
hold it to choose **Send after turn**. With no draft, tap Stop to interrupt.
With a draft, use **Stop** in the chat’s top menu. The message stays visible
but locked while sending. A failed send restores it for editing and retry.
Archived and shared read-only chats do not offer sending.

The plus menu holds attachments, **Plan first**, workspace and MCP controls.
Where the row has room, the number of active MCP servers also shows beside the
model. Tap it to change them.
Tap **Planning** in the toolbar to turn plan mode off.
The app saves draft text, skill and comment references, and completed upload
references in encrypted local storage outside backups. New chat has one draft
of its own and one for each project it opens from.
These drafts survive a process restart. The app does not save local file
bytes or unfinished uploads. Switching deployments or signing out discards
the drafts. During a message edit the saved draft is the one from before
the edit.

With a hardware keyboard, Tab moves through the conversation in reading order
and Shift+Tab goes back. When skill suggestions are open, Tab accepts the
highlighted suggestion. Shift+Enter starts a new line. Enter sends unless
you require Ctrl/Cmd+Enter in your deployment preferences. While an agent is
working, use Ctrl/Cmd+Enter to queue a message, or Alt+Enter if you require
the modifier to send. In an empty composer, press Up to recall the most
recent prompt in this chat. Up moves to older prompts and Down moves to
newer ones. Down past the newest prompt or Escape restores your draft.
Typing ends the cycle. Outside the cycle, Escape closes suggestions,
cancels an edit or stops a running turn.

Queued turns appear above the editor. Edit text, skills and attached file
references, or cancel to return to your draft. With permission, use
**Send now** to steer with an after-turn message, or remove it from the queue.

Open **+ > Attach file** to choose a file, **Photos** or **Camera**
when a camera app is available. You can also paste a file or drop it on
the composer. Pasting 10 or more lines or at least 1,000 characters creates a
text attachment. To insert the text instead, open it and choose **Paste
inline**, or use Ctrl+Shift+V or Cmd+Shift+V on a hardware keyboard.

Attachments show a preview: pictures, the first page of a PDF, the first
lines of a text and, before you send it, a frame of a video. Tap one to open it
on the whole screen, and swipe to reach the others in the same message, answer
or draft. Pinch or double tap to zoom into pictures and PDFs. Other files
download when tapped, and the download button saves any of them. An answer's
files are behind its **Attachments** button. A picture that a tool returns, such as
a screenshot, shows in the tool's step and opens the same way.

Chat attachments upload as soon as you select them. Other file types, such
as ZIP archives, require a running workspace. If the attached workspace is
stopped, choose **Start workspace** under the file, and it uploads when the
workspace is ready. There is no size limit in the app. In an existing chat,
files upload to the workspace immediately. In a new chat they wait until
creation. Removing a reference does not delete a file from the workspace.

On Android 14 and later an upload goes on after you leave the app, and a
notification shows its progress. Closing the app from the recent apps ends it
and drops the file from the draft.
On Android 13, keep the app open while a big file uploads.

Choose **+ > Workspace** to bind a workspace from the same organization.
Select it again to detach. A draft's uploaded workspace files are available
only while that workspace is attached.

Choose **MCP servers** to turn connected servers on or off. Locked servers
are required by your organization. Tap a disconnected server to sign in or
**Manage** to open your deployment’s connection settings. The browser may
require a separate sign-in.

Where Android offers on-device speech recognition, the empty, idle editor
shows **Voice input** instead of Send. Grant microphone access to dictate,
then accept the transcript or cancel to discard it. Accepting does not
send anything.

**Voice mode** in the plus menu, or a long press on the microphone, starts a
spoken conversation with the chat. It listens, sends after a pause, and reads
the answer aloud. The **Voice mode** Quick Settings tile starts one in a new
chat. Settings, **Voice** has the pause, voice, speed and spoken steps. Both
need Android's on-device speech recognizer, and answers are read only by voices
that work offline (`DECISIONS.md` P40).

The pill beside the model shows the logos of the MCP servers that are on.
Tap it to change them. Tap the context meter on the right of the composer,
next to the action button, to see its percentage and inspect token usage
and pinned workspace resources. Expand a group to see which files, skills
or servers are available and which failed to load. In your own chat,
**Manage servers** opens your deployment in the browser if a pinned MCP
server is not running.

Type `/` to find available skills. If multiple sources share a skill name,
choose the qualified entry, such as `/project/review`. In an existing chat,
`/compact` and `/clear` act on conversation context when sent alone and
when no enabled skill has the same name.
Tap the context meter to compact or clear the context without typing, or to
change when it compacts. Your draft stays.

If your project offers actions, tap one in the plus menu to insert a skill
at the cursor or replace selected text. Long press an action to check its
command and description. **More** lists actions beyond the first three.
Choosing an action edits the draft without sending it.

Use **New chat** to start a conversation. The pills above the message
field show the organization and project. Search organizations by display
name or slug, or choose **No project** to clear the project. Tap the pill
beside the model to change which MCP servers are on. Use the plus menu to
attach a workspace.
Changing organizations keeps your prompt, clears both selections and asks
before removing attachments tied to the previous organization.
The first message uses the deployment's available models and your personal
root override when applicable. Tap the model name to choose another model.
**Favorites** lists the models you starred. Stars sync with your account.
**Recent** lists the last three models you sent a message with on this device.
The model list stays open so you can adjust **Effort** at the bottom when
supported. Tap the checkmark to close it. Bars beside the model name show
the effort. If a model no longer offers your level, the next higher one it offers
applies, else its highest, as on the server. Long names are shortened to leave room for actions. You can
answer questions in the conversation, provide your own answer or review a
proposed plan before tapping Implement.

## Home screen and sharing

Long press the launcher icon for **New chat** or **Workspaces**. When a
chat needs a response, **Needs you** shows the count and opens the first
matching conversation. Add the **Agents** widget for up to three of your
active chats, with requests for action first, followed by working and
failed chats. Tap a row to open it, or **New Chat** to start a draft.

Links open the app too: `com.coder.mobile://chat/<id>`,
`com.coder.mobile://workspace/<id>` and `com.coder.mobile://new-chat`, on the
deployment that is open. `com.coder.mobile://agents?prompt=<text>` adds the
text to the new-chat draft. A link never sends a message.

The widget follows the system theme and shows the deployment host, chat
titles and statuses on your home screen. Enabling app lock or signing out
hides these details and removes **Needs you**. Watch updates refresh the
widget while the app is open. Android controls background refresh timing.
If a session needs refreshing, open the app. The app does not save a copy
of the chat list to disk.

Choose **Coder Agents** in the Android Sharesheet to add text, a link or files
to the new-chat draft: up to 10 pictures and 10 other files at once. Text
appends on a new line, and a page's title goes above its link. The app copies
shared files to its cache and deletes them when it starts again. A file that
only a workspace can take stays on the draft until you choose one. Check the
organization and the draft before tapping **Send**. Sharing to the app alone
never uploads a file or sends a message.

The Sharesheet can also suggest up to four of your chats, the ones you opened
last on the open deployment. Android ranks them. Tapping one opens that chat
with the share in its draft, where files upload as picked ones do. If the chat
is archived or gone, a new chat takes the share. The launcher icon's long press
menu can list the same chats. Enabling app lock, switching
deployments and signing out remove the suggestions, because they show titles.

## Assistants

On Android 16 and later, an assistant that supports App Functions can use the
signed-in account in three ways:

- **Check my agents** counts the chats that need you, failed or are working. It
  names them unless the phone is locked or app lock is on.
- **Open chat** opens the chat you name. If none or several match, the app
  shows its search with that name.
- **Ask Coder** opens a new chat with your request in the message field. Nothing
  starts until you tap Send.

App lock comes first whenever a function opens the app. Android and the phone
decide which assistants may call the functions (`DECISIONS.md` P42).

## Workspaces

**Workspaces** starts with `owner:me`. Use **Filter** to pick the owner, include
shared, outdated or dormant workspaces, or narrow the list by status, template
or organization; **Reset** clears every filter. The sheet shows a live count of
the query and the status chips carry counts once all pages have loaded. Pull
down to refresh, or tap the selected tab to scroll back to the top.

Tap a workspace to open its detail page. Cards at the top say
what needs attention: an available update, disabled autostart, unhealthy
agents, dormancy, a build waiting in the queue or a deprecated template. Below
them the page shows each agent's state and
live metadata, the apps you can open in a browser, the linked chat, and
details such as the template version and a copyable SSH command. The page
updates while it is open. Desktop apps are listed but do not open on a phone.
Each agent has a **Startup logs** row that shows running and failed scripts.
It opens the logs with a tab per source, search, copy and share, and follows
new lines until you scroll up.

**Terminal** opens a shell in the workspace, and so do apps that run a command.
The key row has Escape, Tab, Control and the arrows. Control applies to the next
character or arrow. Touch and hold to select, copy or paste. On a hardware
keyboard, Ctrl+Shift+C copies and Ctrl+Shift+V pastes. Pinch to change the text
size. The session stays connected for 30 seconds after you leave the app and
attaches again when you return. Its output stays in memory only.

**Files** opens from the agent's card on the workspace's page, above **Startup
logs**. **Add** uploads a file or makes a folder there, and an entry's menu
deletes it. It follows `DECISIONS.md` P83. The page is in
`com.coder.agents.ui`, and the file
sessions and transfers are in `com.coder.agents.files`;
`shared/files/test_scripts.py` tests the scripts.

**Parameters** edits the template's parameters and starts or restarts the
workspace with them. An update that needs new values opens the same form.
Values stay in memory. Without permission to update the workspace you see the
latest build's values and a dashboard link.

**Schedule** sets the days and time the workspace starts by itself, and after how
many hours it stops. The template can block either part or some days. New hours
apply from the next start, so for a running workspace the app offers a restart.

**Ports** appear with the apps of a connected agent when the deployment has a
wildcard host. Tap a port to open it in the browser. **Open ports** sets HTTP or
HTTPS for them, connects to a port that was not detected, and lists the shared
ports. With permission to update the workspace you can share a port, change its
level within the template's limit, or stop sharing it. `localhost` links in the
terminal open through the forwarded port.

**New workspace** in the list, and **New workspace** in New chat's workspace picker,
create one from a template (`DECISIONS.md` P81). They show only while you are online
and may create a workspace from a template. Pick a template, name the workspace, sign
in to the services it needs, and choose a preset or set the parameters. The new
workspace's page then opens with its first build. From New chat, your draft stays
and the workspace is attached to it. For another owner, or a parameter the app cannot
show, **Create in dashboard** opens the web's form.

Active builds stream their output here. Use **History** for past builds, or
long press a list row for quick actions. The button with two bubbles opens the
agent chat of a workspace. Favorite a workspace you own with the
star on its page or from the quick actions. Favorites come first in the list.
**Attach to a new chat** in both places opens New chat with your workspace
selected, in the workspace's organization. It needs permission to create chats.
Other operations depend on your permissions, the template and the current build. For a dormant workspace, use **Activate** first.
A warning icon marks a workspace whose template was deleted or is hidden from
you. The server lists it but refuses the rest, so a tap only says why, and it
is not offered to chats or to bulk actions (`DECISIONS.md` P76).
A running workspace with a deadline shows when it stops. With permission to
update it, move that time an hour earlier or later on its page.
Activation alone does not start a build. Restart waits for
the stop to succeed before starting. If the app closes in between, it starts
the workspace when you open it again, unless someone else has built the
workspace since. A restart with changed parameters does not do this, because
values stay in memory only. The workspace's other settings stay in the dashboard.

**Delete** on the page or in the quick actions asks for the workspace name,
or `owner/name` for someone else's workspace (`DECISIONS.md` P73).
The page follows the delete build and closes when the workspace is gone. After
a failed or canceled build, template admins can also skip resource cleanup.

If a workspace you own fails while the workspace list is updating, its
failure notification opens that build's log. **Retry** appears when permitted
and checks the build and permissions again before changing the workspace.
The app does not retry failed chat messages automatically.

On deployments with the `enable-ai-workspace-debug` experiment, the page of a
workspace whose build failed has **Debug with Coder Agents** if you can create
chats. It opens New chat with a prompt and the build's log as a text file. You
send the message yourself. Your own New chat draft comes back afterwards, and
the app does not save changes to this prompt.

## Build and run

From this directory, use JDK 21 and an Android SDK with Platform 37.1, Build
Tools 36.0.0, and Platform Tools. Set `ANDROID_HOME` to the SDK directory,
or open `android/` in Android Studio. The Gradle wrapper downloads Gradle.

```sh
./gradlew :app:assembleDebug :app:assembleRelease :app:test :app:lint
python3 tools/check_imports.py
./gradlew :app:installDebug
adb shell am start -n com.coder.mobile/com.coder.agents.MainActivity
```

When a screen, request or stream changes, check the offline demo too. Use
`./gradlew :app:testDebugUnitTest --tests '*DemoServerTest'` to check the
production client against the bundled data. Check an action live, reopen the
screen to verify it, then exit and start a new demo to confirm the reset.

Unit tests use the repository's `shared/fixtures/` directory. They do not contact
a deployment. Use JDK 21 for tests as well as builds: older JDKs can split
emoji sequences in the streaming text tests.

The installed app ID is `com.coder.mobile`. The Kotlin namespace remains
`com.coder.agents`. Installations with the previous app ID are separate apps
and do not share sessions or drafts. The OAuth redirect URI is
`com.coder.mobile://oauth2/callback`.

### Dependency verification

When a dependency changes, regenerate `gradle/verification-metadata.xml` from
this directory. Set `GRADLE_USER_HOME` to an empty directory first: Gradle does
not list some parent files that its cache already has, and CI downloads them.

```sh
./gradlew --write-verification-metadata sha256 \
  :app:test :app:assembleDebug :app:assembleDebugAndroidTest \
  :app:assembleRelease :app:bundleRelease :app:lintDebug :app:lintRelease
```

Look at the new hashes with `git diff -- gradle/verification-metadata.xml`.
Gradle adds only the files of the platform that it runs on. `aapt2` has one file
for each platform and CI runs on Linux, so after a change on a Mac add the hash
of its `-linux.jar` from `https://dl.google.com/dl/android/maven2/` too. Then
run the same tasks with `--offline` to check the metadata.

## What's new

A pull request that changes something for users adds an entry with the next
number at the top of `app/src/main/assets/whats-new.json`. "New" means a number
higher than the highest number the user has seen, not the version code. To
print the entries added since an older commit for Google Play, run:

```sh
python3 tools/release_notes.py OLD_COMMIT [NEW_COMMIT]
```

The second commit defaults to HEAD. The script omits tips and keeps the notes
within Google Play's 500-character limit.

## Send feedback

A build gets its feedback address from the `CODER_FEEDBACK_ADDRESS` environment
variable, or from `address` in `~/.config/coder-play/feedback.properties`. The
value is trimmed and validated at build time. It is never committed to this
repository; `feedback@example.com` is only a sample. A build without an address
hides **Send feedback** in Settings and What's new.

## Release builds

Release builds are unsigned without a signing configuration. To sign locally,
keep the keystore and its properties file outside the checkout. Set
`ANDROID_KEYSTORE_PROPERTIES` to the file path or use the default
`~/.config/coder-play/keystore.properties`. Use an absolute path for `storeFile`.
These environment variables override the corresponding properties:

| Environment variable | Property |
| --- | --- |
| `ANDROID_KEYSTORE_PATH` | `storeFile` |
| `ANDROID_KEYSTORE_PASSWORD` | `storePassword` |
| `ANDROID_KEY_ALIAS` | `keyAlias` |
| `ANDROID_KEY_PASSWORD` | `keyPassword` |

The defaults are version code `1` and version name `0.1.0`. Use a new,
higher version code for every Play upload. For example, to build a bundle
without uploading it:

```sh
./gradlew :app:bundleRelease -PcoderVersionCode=2 -PcoderVersionName=0.1.1 \
  -PcoderCommit=$(git rev-parse --short HEAD)
```

Settings shows the version, and the commit of a build that names one.

R8 shrinks and renames the code of release builds, so test them apart from the
debug build. The bundle carries its mapping file for the crash reports in Play.
For an APK, keep `app/build/outputs/mapping/release/mapping.txt`.

## Compare the designs

Only the debug build includes the offline design activity. Use a 412 by
915 dp emulator at 320 dpi for compact screens and an 880 by 780 dp window
for the last two examples. Switch the system theme to compare both versions
of the handoff. The second example uses the design's sample host
and version, not the result of a live compatibility check.

```sh
adb shell cmd uimode night yes
adb shell am start -S -n com.coder.mobile/com.coder.agents.DesignActivity --es CoderScreen 01-welcome
adb shell am start -S -n com.coder.mobile/com.coder.agents.DesignActivity --es CoderScreen 02-deployment-url
adb shell am start -S -n com.coder.mobile/com.coder.agents.DesignActivity --es CoderScreen 03-notifications-and-lock
adb shell am start -S -n com.coder.mobile/com.coder.agents.DesignActivity --es CoderScreen notification-settings
adb shell am start -S -n com.coder.mobile/com.coder.agents.DesignActivity --es CoderScreen 04-chats
adb shell am start -S -n com.coder.mobile/com.coder.agents.DesignActivity --es CoderScreen 05-chat-actions
adb shell am start -S -n com.coder.mobile/com.coder.agents.DesignActivity --es CoderScreen 05-chat-actions-pinned
adb shell am start -S -n com.coder.mobile/com.coder.agents.DesignActivity --es CoderScreen 06-conversation
adb shell am start -S -n com.coder.mobile/com.coder.agents.DesignActivity --es CoderScreen 07-panel-git
adb shell am start -S -n com.coder.mobile/com.coder.agents.DesignActivity --es CoderScreen 07-panel-terminal
adb shell am start -S -n com.coder.mobile/com.coder.agents.DesignActivity --es CoderScreen 07-panel-terminal-stopped
adb shell am start -S -n com.coder.mobile/com.coder.agents.DesignActivity --es CoderScreen 07-panel-add-panel
adb shell am start -S -n com.coder.mobile/com.coder.agents.DesignActivity --es CoderScreen 07-panel-preview-loading
adb shell am start -S -n com.coder.mobile/com.coder.agents.DesignActivity --es CoderScreen 07-panel-preview-failed
adb shell am start -S -n com.coder.mobile/com.coder.agents.DesignActivity --es CoderScreen 07-panel-preview-frame
adb shell am start -S -n com.coder.mobile/com.coder.agents.DesignActivity --es CoderScreen tool-open-preview
adb shell am start -S -n com.coder.mobile/com.coder.agents.DesignActivity --es CoderScreen work-summary
adb shell am start -S -n com.coder.mobile/com.coder.agents.DesignActivity --es CoderScreen questions
adb shell am start -S -n com.coder.mobile/com.coder.agents.DesignActivity --es CoderScreen markdown
adb shell am start -S -n com.coder.mobile/com.coder.agents.DesignActivity --es CoderScreen project-instructions
adb shell am start -S -n com.coder.mobile/com.coder.agents.DesignActivity --es CoderScreen project-skills
adb shell am start -S -n com.coder.mobile/com.coder.agents.DesignActivity --es CoderScreen project-access
adb shell am start -S -n com.coder.mobile/com.coder.agents.DesignActivity --es CoderScreen model-overrides
adb shell am start -S -n com.coder.mobile/com.coder.agents.DesignActivity --es CoderScreen secrets
adb shell am start -S -n com.coder.mobile/com.coder.agents.DesignActivity --es CoderScreen new-chat-organization
adb shell am start -S -n com.coder.mobile/com.coder.agents.DesignActivity --es CoderScreen 08-composer-model-picker
adb shell am start -S -n com.coder.mobile/com.coder.agents.DesignActivity --es CoderScreen 09-workspaces
adb shell am start -S -n com.coder.mobile/com.coder.agents.DesignActivity --es CoderScreen 10-workspace-actions
adb shell am start -S -n com.coder.mobile/com.coder.agents.DesignActivity --es CoderScreen 10-workspace-delete
adb shell am start -S -n com.coder.mobile/com.coder.agents.DesignActivity --es CoderScreen 22-workspace-schedule
adb shell am start -S -n com.coder.mobile/com.coder.agents.DesignActivity --es CoderScreen 22-workspace-schedule-limit
adb shell am start -S -n com.coder.mobile/com.coder.agents.DesignActivity --es CoderScreen 23-agent-logs
adb shell am start -S -n com.coder.mobile/com.coder.agents.DesignActivity --es CoderScreen 24-workspace-notices
adb shell am start -S -n com.coder.mobile/com.coder.agents.DesignActivity --es CoderScreen 25-workspace-parameters
adb shell am start -S -n com.coder.mobile/com.coder.agents.DesignActivity --es CoderScreen 25-workspace-parameters-viewer
adb shell am start -S -n com.coder.mobile/com.coder.agents.DesignActivity --es CoderScreen 26-workspace-terminal
adb shell am start -S -n com.coder.mobile/com.coder.agents.DesignActivity --es CoderScreen 26-workspace-terminal-exited
adb shell am start -S -n com.coder.mobile/com.coder.agents.DesignActivity --es CoderScreen 26-workspace-terminal-offline
adb shell am start -S -n com.coder.mobile/com.coder.agents.DesignActivity --es CoderScreen 26-workspace-terminal-starting
adb shell am start -S -n com.coder.mobile/com.coder.agents.DesignActivity --es CoderScreen 26-workspace-terminal-error
adb shell am start -S -n com.coder.mobile/com.coder.agents.DesignActivity --es CoderScreen 27-workspace-ports
adb shell am start -S -n com.coder.mobile/com.coder.agents.DesignActivity --es CoderScreen 27-workspace-ports-share
adb shell am start -S -n com.coder.mobile/com.coder.agents.DesignActivity --es CoderScreen 27-workspace-ports-viewer
adb shell am start -S -n com.coder.mobile/com.coder.agents.DesignActivity --es CoderScreen 30-workspace-sharing
adb shell am start -S -n com.coder.mobile/com.coder.agents.DesignActivity --es CoderScreen 30-workspace-sharing-viewer
adb shell am start -S -n com.coder.mobile/com.coder.agents.DesignActivity --es CoderScreen 31-workspace-proxy
adb shell am start -S -n com.coder.mobile/com.coder.agents.DesignActivity --es CoderScreen 31-workspace-proxy-refreshing
adb shell am start -S -n com.coder.mobile/com.coder.agents.DesignActivity --es CoderScreen 32-voice-listening
adb shell am start -S -n com.coder.mobile/com.coder.agents.DesignActivity --es CoderScreen 32-voice-working
adb shell am start -S -n com.coder.mobile/com.coder.agents.DesignActivity --es CoderScreen 32-voice-speaking
adb shell am start -S -n com.coder.mobile/com.coder.agents.DesignActivity --es CoderScreen 32-voice-question
adb shell am start -S -n com.coder.mobile/com.coder.agents.DesignActivity --es CoderScreen 32-voice-failures
adb shell am start -S -n com.coder.mobile/com.coder.agents.DesignActivity --es CoderScreen 32-voice-settings
adb shell am start -S -n com.coder.mobile/com.coder.agents.DesignActivity --es CoderScreen 13-expanded-chats
adb shell am start -S -n com.coder.mobile/com.coder.agents.DesignActivity --es CoderScreen 14-expanded-panel
adb shell cmd uimode night no
```

Geist, Geist Mono, the Lucide icon paths, autolink-java and SnakeYAML Engine
ship with their respective licenses in `app/src/main/assets/licenses/`.

Gradle packages Shiki, Mermaid and remend directly from `shared/rendering/assets/`. No Swift or Node build is required.
The Mermaid and DOMPurify notices ship in `mermaid/NOTICE`.
Shiki and grammar notices ship in `shiki/NOTICE`, including the Apache 2.0
license for the generated `@pierre/diffs` file type table. The remend
notice ships in `remend/LICENSE`. To verify the assets with Node installed,
run `tools/shiki/build.sh --check`, `tools/mermaid/build.sh --check` and `tools/worddiff/goldens.sh --check`
from the repository root.
