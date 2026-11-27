# Orion for Mac — runbook

## Install

On a new Mac, run `bash apps/mac/scripts/install.sh`. It downloads the latest build from GitHub Releases, checks that it was signed with the Orion certificate (it refuses anything else), puts it in `~/Applications`, and opens it.

## How updates work

Every push to `main` that touches `apps/mac` or the design system builds a new version (`1.0.<run number>`), signs it, and publishes a GitHub release tagged `mac-v1.0.<run number>` with `Orion.zip` and `appcast.xml`. The app checks `appcast.xml` at launch and every 6 hours, downloads in the background, and asks once to restart. Updates that are not signed with the Sparkle key are refused. Settings has "Check for Updates…" for an immediate check.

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
- Check that the keyboard rests quietly, with ⌥ in Orion blue. Clicking ⌥ does not show a wand. Press and release Option on its own to summon from an open pane. With Reduce Motion on, Waly appears briefly in place.
- Check that the floating tool strip starts open. Click its X to collapse it into the Orion logo, then click the logo to reopen it. The pane content should stay in place. Open Docs, Canvas and Browser with D, C and O or click their keys. Drag a tool from the palette onto the workspace and check that its pane opens. Drag a closed tool and release over the palette or outside the workspace. Confirm it stays closed, then click it to open. Check the full pane, side-by-side and three-pane layouts. Terminal and T are disabled. Close a pane and check that the others reflow. Press the letter for an open tool from the workspace background and check that its pane flashes.
- Click into a pane and check that it receives the keyboard and gains an outline. Click the workspace background or press Escape to release pane focus. Use ⇧⌘K to switch to Classic view and back.
- Type a title and body in Docs, switch projects and return. The draft should survive. Import a PDF, check the Quick Look preview, then return with “Your doc.” Type `cot` in the editor and check that it opens no tools.
- In Browser, submit `apple.com` and check that the page loads and the HTTPS lock appears. Search for `pixel art` and check that DuckDuckGo opens. Typing in the address field should open no tools.
- Open Canvas, pan and zoom, and check that clicking the board gives Canvas focus. Open a Build Star preview from Classic view, switch back, and open Canvas. Check the preview position and the live edit pencil. Close Canvas, then check that Classic chat still loads.
- Drag a PDF over the workspace and check the blue drop outline. Release it, check Quick Look, and summon Waly to see its question. Drop a second file and check that it replaces the preview. From the workspace background, paste a GitHub URL and check that Browser opens it and that Waly names the repo when summoned. Paste into Docs and check that it inserts text into the draft. Paste plain text from the workspace background and check that Docs previews it and preserves the draft.

### Waly voice (Part 2)

1. First summon: tap ⌥ in a project. macOS asks for the microphone, then speech recognition. Allow both.
2. Say "no" to the microphone (reset with `tccutil reset Microphone com.orion.app`): Waly's bubble explains and points to System Settings. Docs, Canvas and Browser still work.
3. Live words: tap ⌥, talk; your words appear beside the wand as you speak. First time only: "Getting Waly's ears ready…" while the speech model downloads.
4. Tap ⌥ to send: the arrow comes back, the wand sways at that spot, then a pill ("Done.") or a typing bubble for a question. The message is in Classic view's chat.
5. Silence: tap ⌥ twice without talking → "Didn't catch that. Tap ⌥ and try again", gone after 3 s.
6. esc while listening: nothing is sent; the wand and words disappear.
7. "Open canvas" opens Canvas instantly with an "Opened Canvas" pill; nothing is sent.
8. Circle: with Browser open, tap ⌥, drag round a button, say "make this blue", tap ⌥. The trail fades; the message ends "Circled: Browser button “…”." with a picture attached.
9. Typing: ⌥E in Docs types é and does not summon Waly. Holding ⌥ for half a second does nothing.
10. Drop a PDF: no wand appears. Tap ⌥: the bubble asks "What do you want me to do with <name>?".
11. Settings → Waly → "Read Waly's replies aloud": the next reply is spoken. Off by default.
12. Reduce Motion on: the wand stays still in every state; the bubble shows its text at once.
