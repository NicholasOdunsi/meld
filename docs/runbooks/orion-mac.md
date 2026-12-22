# Orion for Mac — runbook

## Install

On a new Mac, run `bash apps/mac/scripts/install.sh`. It downloads the latest build from GitHub Releases, checks that it was signed with the Orion certificate (it refuses anything else), puts it in `~/Applications`, and opens it.

## How updates work

Every push to `main` that touches `apps/mac`, the design system, the connector or its bundled dependencies builds a new version (`1.0.<run number>`), signs it, and publishes a GitHub release tagged `mac-v1.0.<run number>` with `Orion.zip` and `appcast.xml`. The app checks `appcast.xml` at launch and every 6 hours, downloads in the background, and asks once to restart. Updates that are not signed with the Sparkle key are refused. Settings has "Check for Updates…" for an immediate check.

### Paired connector updates

The signed app includes the agent and CLI from the same commit. On launch it reads the installed build from the first line of `~/Library/Application Support/Meld/connector/current/agent.mjs`, or from `orion-build` beside it for agents that predate that line. For CLI builds from source, the signed release must contain the installed commit in its Git ancestry. An unknown source stays pinned. Pairing and Keychain credentials are unchanged.

Orion asks the agent whether it is idle. A busy agent keeps working and claiming tasks, and Orion keeps asking until outstanding claims, tasks and provider setup have finished. A build that lost its gateway connection counts as busy for ten minutes because the build engine may still be working. Before reporting idle, the agent stops claiming and shuts down the build engine, which would otherwise outlive the restart. It never stops an engine that is still running a build, or one it cannot get an answer from. The agent stays paused until the update ends, or for five minutes if Orion disappears. It saves both scripts in `connector/previous` before updating. A legacy agent cannot report idle, so its replacement waits for a natural process restart such as the next login. Orion commits the build after the first acknowledged gateway heartbeat. If startup fails or no confirmation arrives within 60 seconds of the restart, Orion asks the new agent whether it is idle, waits for any tasks it has started, then restores both scripts and restarts the previous agent. During this recovery, an agent that does not answer within 30 seconds is treated as hung. An installed agent that hangs before it answers the first idle request is left alone, and the update waits. If Orion is reopened during an update, the new agent again gets 60 seconds to connect before a rollback.

Check `~/Library/Application Support/Meld/logs/agent.log` for the startup version, connection events and claims. The agent rotates it to `agent.log.1` at 2 MiB. Both files are owner-only. The gateway receives the version on each heartbeat.

After a brief socket error, close or missing pong, provider tasks can continue for up to eight seconds while reconnecting. Output is replayed only after the same attempt's lease is renewed. A missing renewal, expired grace period or more than 2 MiB of unacknowledged output during the outage stops the attempt. Build tasks can change files, so they never resume this way: the connector stops following the build as soon as it disconnects. A heartbeat that goes unacknowledged for two periods (60 seconds) also stops active attempts.

Node's clock on macOS keeps running during sleep, so the agent cannot tell sleep from a blocked process. After either, it pings the gateway at once and reconnects if there is no answer within 10 seconds. Tasks survive if the connection did. Changing the system clock has no effect.

Builds are signed with the self-signed "Orion Self-Signed" certificate. The app carries the `disable-library-validation` entitlement (`apps/mac/AppBundle/Orion.entitlements`); without it macOS will not load Sparkle into a self-signed app.

## Publish an update by hand

    gh workflow run "Mac release"
    gh run list --workflow "Mac release" --limit 1
    gh release view --json tagName,assets

## Roll back

Sparkle only moves forward, so a rollback means publishing the older code with a higher number: re-run the workflow on the older commit.

    gh workflow run "Mac release" --ref <older-branch-or-tag>

(`--ref` needs a branch or tag; push one at the older commit first.) The new release gets a new, higher number and becomes the latest.

## Keys and where they live

GitHub secrets: `ORION_MAC_CERT_P12`, `ORION_MAC_CERT_PASSWORD`, `SPARKLE_ED_PRIVATE_KEY`. An encrypted disk image containing the certificate file, its password and the Sparkle private key is stored in the owner's iCloud Drive as `Orion signing backup.dmg`. Keep the disk image password somewhere safe outside this Mac. Losing the Sparkle key means no more updates until everyone reinstalls. Never commit these. The public values (`SUPublicEDKey` in Info.plist, the certificate fingerprint in `install.sh`) are safe in the repo.

## Local development

Point the app at a local server:

    defaults write com.orion.app OrionBaseURLOverride http://127.0.0.1:3000

Build and install a local copy with `apps/mac/scripts/build-app.sh`. Local builds are version 0, so Sparkle will offer the newest release; that is how a dev build becomes the real one.

Notes:

- Shelf reconnects itself whenever you are signed in to Orion, so "Disconnect" only lasts until the next page load. To really stop Shelf, quit Orion.
- Do not rename or recreate `mac-release.yml`: that resets the build number to 1 and Sparkle would stop offering updates. If you must, bump the numbering.
- A local dev build (version 0) is replaced by the latest release automatically when you quit it.
- If a dev build ever connected Shelf, run `security delete-generic-password -s com.orion.app` before installing the release.

## Email template

The sign-in email (6-digit code) is set online with the Supabase Management API. Put the owner's access token in `.context/supabase-token.txt`, run this, then delete the file:

    TEMPLATE="$(cat supabase/templates/magic-link.html)"
    curl -fsS -X PATCH "https://api.supabase.com/v1/projects/edpqfigqmtbqzaauhquc/config/auth" \
      -H "Authorization: Bearer $(cat .context/supabase-token.txt)" -H "Content-Type: application/json" \
      -d "$(jq -n --arg c "$TEMPLATE" '{mailer_subjects_magic_link: "Your Orion sign-in code", mailer_templates_magic_link_content: $c}')"

The response should contain `"mailer_subjects_magic_link":"Your Orion sign-in code"`.

## Sign-in email (set 2026-11-08)

Supabase's free tier only allows editing email templates with a custom email
sender, so Orion's auth emails go through the owner's Gmail:

- SMTP: `smtp.gmail.com:587`, user and sender `odunsinicholas@gmail.com`, sender
  name "Orion", password = a Google **app password** named "Orion sign-in
  emails" (myaccount.google.com/apppasswords). Deleting that app password breaks
  sign-in emails; to rotate it, make a new one and update Supabase → Auth → SMTP.
- Magic-link template = `supabase/templates/magic-link.html` (code + link),
  subject "Your Orion sign-in code". Online OTP length set to **6** (it was 8;
  the sign-in page expects 6). Email rate limit raised from 2 to 30 per hour
  (`rate_limit_email_sent`); Supabase also enforces 60 s between emails to one address.

## Acceptance — 2026-11-08

The owner checked these on the installed Orion app, and the update was checked
on this Mac:

- [x] Orion 1.0.2 opened from `~/Applications/Orion.app`; the owner signed in
  with the six-digit email code, and Shelf connected to the Orion workspace
  without a pairing code.
- [x] Dropping an image on the menu-bar O saved it to Inspiration.
- [x] Closing the window removed the Dock icon while Shelf stayed in the menu
  bar; Open Orion brought the window back on the same page.
- [x] An AI reply produced a Mac notification while another app was active;
  clicking it opened the room.
- [x] A native file picker opened. A 6.9 MB PDF then failed to upload because
  the online upload route exceeds Vercel's 4.5 MB request limit. Direct uploads
  to Supabase are deferred to a separate task.
- [x] Quitting and reopening restored the Testing room, window size and position.
- [x] Opening with Wi-Fi off showed "Can't reach Orion"; reconnecting Wi-Fi
  reloaded the room automatically.
- [x] GitHub published `mac-v1.0.3` with `Orion.zip` and `appcast.xml`. Orion
  1.0.2 offered the update in Settings; Install and Relaunch reopened the room.
  Settings and the installed app bundle showed 1.0.3, with no password or
  permission prompt.
- [x] After a Mac logout and sign-in, Orion 1.0.3 opened quietly in the menu
  bar (one O, no window). Open at login remains on.
- [x] The owner's existing Taste board is present in Orion under Inspiration →
  Your taste, with saved design language, colours, typography and layout habits.
- [x] An encrypted `Orion signing backup.dmg` in iCloud Drive contains the
  certificate, certificate password and Sparkle private key; the three copies
  matched the local originals. The disk image reports encryption enabled.
  Local copies under `.context/orion-mac-signing/` were deleted after the
  owner confirmed the backup.
- [x] Old `Orion Shelf.app` moved to Trash; its `com.orion.shelf` keychain
  item deleted. Shared outbox at `~/Library/Application Support/Orion/shelf-outbox`
  kept. Orion 1.0.3 and `com.orion.app` keychain left in place.
- [x] Owner disconnected the old Shelf device row in web Settings → Shelf.

## Workspace (Part 1)

Run the isolated demo with `bash apps/mac/scripts/preview.sh` and open a project.

- Open a project and check that the workspace fills the window with the sidebar hidden. Home should return to Overview and restore the sidebar preference. The plus button should open New Project. Check that the project tab sits on the traffic-light row and has a visible close button. Closing the tab should return to Overview.
- Check that the keyboard rests quietly, with ⌥ in Orion blue. Clicking the ⌥ key on screen should leave Waly hidden. Press and release Option on its own to summon Bloom beside the pointer in an open pane.
- Check that the floating tool strip starts open. Click its X to collapse it into the Orion logo, then click the logo to reopen it. The pane content should stay in place. Open Docs, Canvas and Browser with D, C and O or click their keys. Drag a tool from the palette onto the workspace and check that its pane opens. Drag a closed tool and release over the palette or outside the workspace. Confirm it stays closed, then click it to open. Check the full pane, side-by-side and three-pane layouts. Terminal and T are disabled. Close a pane and check that the others reflow. Press the letter for an open tool from the workspace background and check that its pane flashes.
- Click into a pane and check that it receives the keyboard and gains an outline. Click the workspace background or press Escape to release pane focus. Use ⇧⌘K to switch to Classic view and back.
- Type a title and body in Docs, switch projects and return. The draft should survive. Import a PDF, check the Quick Look preview, then return with “Your doc.” Type `cot` in the editor and check that it opens no tools.
- In Browser, submit `apple.com` and check that the page loads and the HTTPS lock appears. Search for `pixel art` and check that DuckDuckGo opens. Typing in the address field should open no tools.
- Open Canvas, pan and zoom, and check that clicking the board gives Canvas focus. Open a Build Star preview from Classic view, switch back, and open Canvas. Check the preview position and the live edit pencil. Close Canvas, then check that Classic chat still loads.
- Drag a PDF over the workspace and check the blue drop outline. Release it, check Quick Look, and summon Waly to see its question. Drop a second file and check that it replaces the preview. From the workspace background, paste a GitHub URL and check that Browser opens it and that Waly names the repo when summoned. Paste into Docs and check that it inserts text into the draft. Paste plain text from the workspace background and check that Docs previews it and preserves the draft.

### Waly voice (Part 2)

1. First summon: tap ⌥ in a project. macOS asks for the microphone, then speech recognition. Allow both.
2. Say "no" to the microphone (reset with `tccutil reset Microphone com.orion.app`): Waly's bubble explains and points to System Settings. Docs, Canvas and Browser still work.
3. Live words: tap ⌥, talk; your words appear beside Bloom as you speak. The arrow remains visible. Drag to circle a target and check that Bloom winks. First time only: "Getting Waly's ears ready…" while the speech model downloads.
4. Tap ⌥ to send: Bloom looks up while planning, scans while editing, then smiles on success or raises a brow for a question. Pan and zoom during a Canvas edit. Check that Bloom follows the circled copy, parks when it leaves the viewport and returns when it reappears.
5. Silence: tap ⌥ twice without talking → "Didn't catch that. Tap ⌥ and try again", gone after 3 s.
6. esc while listening: nothing is sent; Bloom and the transcript disappear.
7. "Open canvas" opens Canvas instantly with an "Opened Canvas" pill; nothing is sent.
8. Circle: load a page in the Browser pane, tap ⌥, drag round a button, say "make this blue", and tap ⌥ again. Watch the blue trail fade. Press ⇧⌘K to open Classic view and check the sent message for "Circled: Browser button “…”." and a picture of the circled area.
9. Typing: ⌥E in Docs types é and does not summon Waly. Holding ⌥ for half a second does nothing.
10. Drop a PDF: Bloom stays hidden. Tap ⌥: the bubble asks "What do you want me to do with <name>?".
11. Open Home, then choose Settings in the sidebar. Under Waly, turn on "Read Waly's replies aloud". The same switch is in Orion → Settings (⌘,). The next reply is spoken. Off by default.
12. Reduce Motion on: Bloom holds a distinct pose for each state and the bubble shows its text at once. Check that the outline stays fixed with motion enabled too.

### Edit a website by voice

1. Run `bash apps/mac/scripts/preview.sh --live` and sign in to Orion Online in **Orion Live Preview**. This copy uses its own app identity and works with the AI connections on the signed-in workspace.
2. Use a test project with Codex or Claude connected on this Mac. Paste the GitHub repo URL into the workspace. Waly’s bubble shows the URL, **Run the site** (main), **Explain the code**, and a smaller **Open on GitHub** link. Browser opens after you choose to view the link or the local server is ready.
3. Click **Explain the code** (or tap ⌥ and say “Understand the repo”): Waly reads the repo, approves read-only file listing itself, and shows a short plain-English summary in the bubble with **Run the site** next. Or click **Run the site**, or say “Start the dev server.” Waly’s bubble shows linking, the current Build step, server startup, and page loading. If Build needs permission, use **Approve** or **Decline** in the bubble. Waly announces success once the local page loads.
4. On the local preview, tap ⌥, circle the **Sign up** button, say “Make this blue,” then tap ⌥. The edit continues the same Build Star and includes the page path and the circled button’s label. Browser refreshes the preview when the build completes. You can also say “Edit the website” followed by a change to give a command without circling.


### Put the live site on Canvas with Waly

1. In a project with a live preview, say “Show me this website on the Canvas.” Canvas should open and focus the live site beside the design screens.
2. Stop the dev server and repeat the request. Choose **Run the site** in Waly’s bubble. If setup asks for approval, answer it and check that the preview opens on Canvas when ready.
3. With the updated web app, connector and database migration, try “Can I see the running site alongside my designs?” An ambiguous request may offer **Show the site on Canvas** and **Just answer**.


### Create or revise a Canvas design with Waly

1. With a design provider connected, say “Make me a prototype of a settings page.” Waly should show progress, then open Canvas and focus the new design.
2. Circle one design frame and say “Make the header bigger.” Check that the same frame shows the change and the previous version is available in the screen’s history.
3. Circle two different frames and ask for an edit. Waly should ask for a single screen.


### Write or revise a draft with Waly

1. Say “Write a document about our onboarding plan.” Waly should show writing progress and open the editable draft in Docs when it finishes.
2. With that draft visible, say “Add a section about training.” Waly should update its text. Click **Undo** in the Waly bubble to restore the draft from before the edit.
3. Write a second document, then use **Documents** to switch back to the previous draft. Reopen the project and check that Docs remembers the selected draft.


### Draw a diagram on Canvas with Waly

1. Say “Sketch the sign-up flow with a decision for a valid email.” Waly should open Canvas and focus the new drawing after it saves.
2. Move a box and check that its arrow stays attached. Edit the text or move a note as you would with any Canvas shape.
3. With other content near the viewport, ask for a second sketch. It should appear in clear space. Reload the project and confirm both sketches are still on Canvas.

## Native Canvas, Part 1 (board)

Turn on Settings → "Use the new Canvas". Open a project with an existing web board.

1. Every shape from the web board shows in the same place (rectangles, ellipses, diamonds, triangles, lines, arrows, pen, text, frames, Star areas, screens).
2. Trackpad: two-finger pan, pinch zoom, ⌘-scroll zoom. Zoom reaches 1% and 3000%.
3. Each dock tool draws; shortcuts V H F P R O Y D L A T 9 E switch tools.
4. Select, ⇧-select, marquee, move, resize (⇧ keeps shape), delete, ⌘D, ⌘Z, ⇧⌘Z, arrows nudge.
5. Shape panel changes fill, stroke, thickness, style, corners, opacity and text size; each is one undo step.
6. Drop a PNG from Finder, paste a copied image, and use the Image tool. All three land and survive a relaunch.
7. Wait 2 s, quit Orion, open the same project on the website: every change is there and the web can edit it.
8. Edit on the website, then edit on the Mac without reloading: the Mac shows "This Canvas changed somewhere else." Reload fixes it.
9. Turn the switch off: the old Canvas is back with the same content.

## Native Canvas, Part 2 (live frames)

1. Double-click a design screen: it goes live with a blue outline; clicking selects an element; "Use it" makes buttons work.
2. Tweak text, colour, size, spacing and corners. The page updates each time; Undo and Redo work.
3. Leave it for 2 s, reopen it on the website: the change is there as one new version.
4. Code tab: edit, pause, and the page updates. Break the code: "Can't run this yet:" shows and the page keeps the last good version.
5. Paste a React component (Phone): it lands to the right, opens live, and survives relaunch.
6. A screen with an endless loop shows "This screen stopped responding" with Reload, and the board stays usable.
7. Build Star with a running preview: the app shows inside its Star area and follows pan and zoom.
8. Edit preview: pick a heading, change text and colour; the file changes on disk; Undo works.
9. Sizes: phone, tablet and desktop show next to the Star area, each with the right layout; Sizes off removes them.

## Native Canvas, Part 3 (visual editing)

On a Next.js + Tailwind Build Star with its preview running and Edit preview on:

1. Layers lists the page; hovering a row outlines the element; clicking selects it.
2. Drag a card above its sibling: the page and the file both change; Undo puts it back.
3. Drag an element out of a .map() list: the "built by code" message shows and nothing changes.
4. Add a Button after a heading; Remove it; Undo brings it back.
5. Styles: remove a class and add one; the page updates once per pause.
6. Brand: change the primary colour; every place using it changes.
7. Pages: every page is listed; clicking one navigates the preview.
8. History: an edit and a build each left a checkpoint; Go back restores the files and keeps a "Before going back" checkpoint; going back to that restores the newer state.
9. `git status` and `git log` in the build's worktree show no commits or staged files from Orion.

## Native Canvas, Part 4 (Waly) and default switch

1. A fresh install opens the new Canvas without touching Settings.
2. "Draw the onboarding flow" adds a labelled flow chart near the middle of the view, once, and the website shows it too.
3. Circle a rectangle and say "what is this?": Waly's request lists the rectangle and its label.
4. On a Build preview: circle a button, "make this red" → it turns red, Done pill, ⌘Z / Undo in the panel reverts.
5. Circle a card then the header, "move this under the header" → the card moves; the file changed.
6. Circle something inside a .map() list, "remove this" → Waly explains it can't and offers to ask Orion.
7. Settings → turn "Use the new Canvas" off → the old Canvas comes back; on again → the new one.
