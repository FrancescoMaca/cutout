# Cutout

A notch app for macOS. It borrows Notchly's look and hover motion and adds a tabbed panel with more tools in it.

## Screenshots

Everything below is the app running with made-up data: a test song, a test city, invented calendar events. Nothing in the pictures comes from a real library, inbox or clipboard.

### The island

| Home | Music |
| --- | --- |
| ![Home](docs/screenshots/island/home.png) | ![Music](docs/screenshots/island/music.png) |
| **Timer and stopwatch** | **System monitor and fan control** |
| ![Timer](docs/screenshots/island/timer.png) | ![System](docs/screenshots/island/system.png) |
| **Weather** | **Weather in a storm** |
| ![Weather](docs/screenshots/island/weather-rain.png) | ![Thunderstorm](docs/screenshots/island/weather-storm.png) |
| **Quick settings** | **Closed, with a song playing** |
| ![Settings](docs/screenshots/island/settings.png) | ![Closed](docs/screenshots/island/closed-music.png) |

### Popups

| Notification | Bluetooth device |
| --- | --- |
| ![Notification](docs/screenshots/island/notification.png) | ![Device](docs/screenshots/island/device.png) |
| **Agent needs approval** | **Agent task finished** |
| ![Needs approval](docs/screenshots/island/agent-approval.png) | ![Task finished](docs/screenshots/island/agent-done.png) |

### Audio Mixer add-on

| Mixer | Routing |
| --- | --- |
| ![Mixer](docs/screenshots/audio-mixer/mixer.png) | ![Routing](docs/screenshots/audio-mixer/routing.png) |
| **Soundboard** | **Devices and virtual devices** |
| ![Soundboard](docs/screenshots/audio-mixer/soundboard.png) | ![Devices](docs/screenshots/audio-mixer/devices.png) |

### Settings

| Appearance, with a live preview | Idle Display |
| --- | --- |
| ![Appearance](docs/screenshots/settings/appearance.png) | ![Idle Display](docs/screenshots/settings/idle-display.png) |
| **Calls** | **Shelf and screenshots** |
| ![Calls](docs/screenshots/settings/calls.png) | ![Shelf and screenshots](docs/screenshots/settings/shelf-and-screenshots.png) |
| **Add-ons**: pick the features you want, and remove the rest | |
| ![Add-ons](docs/screenshots/settings/add-ons.png) | |

The pictures are taken by the app itself. Put a file called `shot-request` next to a copy of Cutout in the project's `build` folder and it goes through each page and popup with the Testing page's data (see `ScreenshotRun.swift`).

## Settings window and notch themes

Open it from "All settings…" on the Settings page in the island, or from the menu bar icon. The sidebar groups its pages under Cutout (General, Appearance, Displays, Idle Display), Activities (Music, Battery, System Indicators, Calls, Notifications), Features (Shelf & Screenshots, Default Apps, Weather, Agents, Projects) and Extensions (Add-ons). Testing is under Advanced, and only shows once Show Developer Tools is on in General. Its search field looks through category names, setting names and descriptions; picking a result opens the page and lights up the setting. The window remembers the last page, its size and its position. It follows light and dark appearance and uses standard macOS controls.

Where a setting needs a macOS permission, the page says when it's missing and links to the right part of System Settings. macOS has no way to check permission to record system audio, so the Audio Visualizer never says it's granted.

On a black wallpaper or a dark window, a colored edge keeps the island visible. It's strongest along the bottom and fades out toward the top of the screen. Under Appearance, set Edge Glow to Automatic, which is the default, to a color of your choice or to Off. Automatic uses the artwork's color for music, green for a call, orange for a timer and a soft blue otherwise. Nothing can be seen where a Mac's real notch is, so with the glow on, the island reaches a few points past it at the bottom and sides. Notch Clearance sets how far.

## Testing page

Settings has a Testing page for seeing how the island copes without waiting for the real thing. It can show notifications, devices, screenshots, charging, Claude Code alerts, volume, brightness, Focus and network popups, the clipboard warning, and it can stand in a made-up call, song, timer, forecast or battery reading, including awkward ones such as very long names or a call about to pass an hour. A delay gives you time to move the pointer or switch apps first. Nothing on the page is saved, Reset All goes back to real values, and a test song never controls your music player.

Under Appearance, pick the Island Style: Dark, Tinted or Frosted. Tinted is the default. Artwork Tint has its own switch under Now Playing, and is on by default. While a song is showing on the music page, the glass is tinted by its artwork, whichever style you picked. In glass the top stays black to blend with the notch and the rest fades into a blur of what's behind. Transparency sets how much shows, and Apply to Hover Preview puts the glass on the hover preview too, with the tint when the preview shows the song. The Transparency settings only appear when something uses glass. The closed notch and popups are always black, and so is the open island while Reduce Transparency is on.

The glass is there as soon as the island starts to open, and the blur moves with it as it changes size. Going back to the closed notch or another black state, it turns black at once.

The island's blur is the standard macOS one, not Liquid Glass. Its panel never becomes the active window, and Liquid Glass is drawn washed out there.

## A different output and volume for each app

On the Music page, scroll over the title to pick a player, then:

- The output button, under "Only <app>", sends that app to its own output. Under "Whole Mac" it switches everything else, as before.
- The volume button shows two sliders: the app's own on top and the Mac's below. The app's level is a share of the volume of the output it plays on.

For example, a video in Chrome on headphones at 50% and Music on a Bluetooth speaker at 20%. It also gives a working slider on outputs with no volume of their own, such as many monitors.

- It goes by app, not by tab. Two tabs in one browser share the setting.
- It needs permission to record system audio, the same as the visualizer. Nothing is recorded.
- Cutout has to be running. When it quits, every app plays as it did before.
- Video can run slightly ahead of or behind the sound on a Bluetooth output chosen this way, as the app doesn't know about the delay.
- For half a minute after you choose it or pause, Cutout keeps the connection open, so resuming is seamless. After a longer pause, a split second may come out of the Mac's own output when the sound starts again.

## What's in it

The menu starts with these, in this order. Everything else is on the Customize page for you to add:

| Page | What it does |
| --- | --- |
| Home | Tiles for an active call, music and a timer (or the time), with cards for weather, your next events and a camera mirror. |
| Music | Artwork, scrubbing, volume and shuffle, plus lyrics for Apple Music, Spotify and songs playing in a browser such as YouTube (found by artist and title, with the video's extras like "(Official Video)" ignored; videos that aren't songs get nothing), either two lines under the closed island or the whole song. A button opposite the lyrics button shows where the sound is going, such as AirPods or a Bluetooth speaker, and switches it, either for the whole Mac or for just the app being shown. The volume button gives that app its own slider above the Mac's. |
| Shelf | Drag files onto the notch to park them. Drag them back out, open them, or AirDrop them. |
| Clipboard | Searchable history with filters for text, links, images, files and pinned items. Text that looks private is flagged with a warning triangle and kept in memory only. |
| Settings | The most used switches, the idle display page, plus a button for the full settings window. |
| Customize | Last in the menu. Reorder pages, hide them, or add the ones below. Up to 8 fit. |

These are on the Customize page. Open them from there or add them to the menu:

| Page | What it does |
| --- | --- |
| Timer | Up to 8 countdowns and stopwatches at once, each with its own name. |
| Passwords | Search the password vault and copy logins. See "Password vault" below. |
| Prompter | Paste a script and read it as large lines that scroll like lyrics. |
| Quick launch | A dashboard of the apps you choose. Click one to open it. The + shows the apps installed on your Mac to tick off, with Other app… for one that isn't in the list. Right-click an app to remove it. |
| Screenshots | New captures show up as they're saved. Drag one into another app, copy it, or find it in Finder. A screenshot copied to the clipboard with Control-Command-Shift-4 is saved too, in Cutout's own folder (`~/Library/Application Support/Cutout/Clipboard Screenshots`), and deleted after 5 minutes, 15 minutes, 30 minutes, 1 hour or never, as set under Settings > Features. |
| Projects | Settings > Projects finds the development projects in Documents (a folder with a `package.json`, `Package.swift`, `Cargo.toml` and so on; a folder holding a few of them is a group) and says what each is, such as Discord bot, Server or Website. For a project nobody has touched for 1 week, 2 weeks or a month, Cutout can delete the folders a command can bring back (`node_modules`, `.venv`, `Pods`, `target`, `.build`), but only when a lockfile says exactly what to put back, and in a git repository only when git ignores the folder. When the project opens in VS Code (or Cursor), Xcode, or a terminal, Cutout runs the install command (`npm ci`, `pnpm install --frozen-lockfile`, `uv sync --frozen`, `pod install`...) by itself. Nothing is uploaded, and your own files are never touched. Xcode detection needs the Accessibility permission. Settings > Projects shows four suggestions at a time (with Show More), the projects added so far as a tree with each group in its own color, and a Project Browser window that lists the folders of Documents as they are on disk with every project marked where it sits. A folder marked "Not a project" stays visible there, with an Undo, and a folder whose dependencies were freed shows them as a ghost row. |
| Weather | Current conditions, the next few hours and a 4 day forecast for a city you pick, over a sky that matches the weather: clear, night, cloudy, fog, rain, snow or thunderstorm with soft lightning. With Reduce Motion on, the sky stays still. Weather data is by [Open-Meteo](https://open-meteo.com/) (CC BY 4.0). To preview a sky, use Weather on the Testing page. |
| System | CPU, memory, disk space, network speed, CPU and GPU temperature and fan speeds, with manual and curve fan control (see Fan control). The readings are sampled while the page is open, or while an idle display item needs them. |
| Bluetooth | Paired devices, battery levels where macOS reports them, and a popup when one connects. |
| Quick actions | Keep awake, app launcher with favorites, and your Apple Shortcuts. |

Each page sets its own island size. The menu icons stay in place while it resizes.

Resting the pointer on the closed island shows a preview: the player while something is loaded, otherwise the call or the running timer, otherwise the time and battery. Album art is round, with a ring that fills as the track plays, and the bars follow the audio. With no artwork, as with most video files, the playing app's icon takes its place.

With more than one player holding something, such as Music and a video in a browser, scroll up or down over the player on the Home or Music page to move between them. Dots at its side show which one you're on. The closed island keeps the one you picked until something else starts playing or that one goes. macOS names one player as current and sends its media commands only there, so for the others the buttons work with Apple Music and Spotify, which Cutout tells directly (macOS asks you to allow it once), and are off for everything else. The app holding that place can be one with nothing to play, such as Messages after a clip. A browser counts as one player, however many tabs are playing. This relies on private parts of macOS, and only copies made with `build.sh` or `dmg.sh` have it.

Hover over a menu icon to see the page's name beside it.

The header also has keep awake, a pin that holds the island open, and the battery level.

The island stays put when you move between desktops and full screen apps, whether you swipe or use Control and the arrow keys.

When the screen locks, the island empties and shrinks into the notch. After you unlock, it grows back out. On a screen without a notch it uses the top edge.

### Full-screen video

When a video is full screen on the island's display, the island shrinks into the notch and stays out of the way. On a display without a notch it disappears completely. It comes back as soon as you leave full screen or move to another space. After a pause it waits about 10 seconds, so the gap between episodes doesn't bring it out.

All of these have to be true:

- A web browser or video player has the whole display. Other apps keep the island, and so does half of a Split View.
- It is keeping the display awake, which happens while a video plays.
- In a browser, the video's page has taken over the window, with no toolbar showing. A browser that is only in full screen keeps the island, even with a video playing on the page.

The last check reads the browser's window through Accessibility. Without that permission, browsers keep the island. If a browser is in full screen with its toolbar set to hide, Cutout may not be able to tell it from a full-screen video. Video calls and slides in a full-screen browser page count like any other video.

While it's hidden, hovering does nothing and Cutout's popups don't show. A finished timer or an agent alert appears once the island is back, and notifications show as normal macOS banners. Opening the island from the menu bar icon brings it back early. To turn this off, use Hide for Full-Screen Video under General.

### Several things at once

The closed island can show a call, a timer and music side by side, so you can see a FaceTime call and the song playing together. With two, one sits on each side of the notch, each with its icon first, so the artwork is always left of the sound bars. A third joins the narrower side. The island widens to fit, which covers more of the menu bar.

Set the limit with "Live activities at once" on the idle display page in the island, or "Show at Once" under Idle Display in the settings window. It goes from 1 to 3 and starts at 2. With more going on than the limit, a call comes first, then timers, then music. Paused music still counts while the player has a track loaded. The hover preview has one in the middle at a time, and Home lists them. With music playing alongside a call or a timer, hovering puts the music in the middle and keeps the call or timer left of the notch. Click it to bring it to the middle, which moves the music to the right of the notch. Click the music to swap back. With all three, the call and timers both sit on the left. A call and a timer without music swap the same way.

When the song changes, the island normally pops down to show its name. It skips that during a call, or while a timer is sharing the island with the music.

### Idle Display

Choose what stays on the closed island, on either side of the notch: battery, time, date, weather, next event, CPU, memory or download speed. Find it under Settings in the island ("Idle display…") or under Idle Display in the settings window, which has a preview of the closed island. Each side holds up to 3 items, fewer if they're wide, and the window says so when a choice doesn't fit. Items appear in the order you add them. The island widens to fit, which covers more of the menu bar.

Calls, music and running timers take over the closed island unless you turn on "Keep Items During Activities". With several live activities showing, some items may be left off to make them fit. Weather needs a city, and next event needs Calendar access. It shows the start time of the next timed event among your upcoming ones. A dash means there's nothing to show yet.

### Timers

Click a preset circle to start a countdown, or set your own length with minus and plus (hold to keep counting) and press Start. For a stopwatch, switch to Stopwatch and add one. Each gets a row, and past three the list scrolls. Click its name to change it, press the ring to pause or resume, and press the cross to remove it. A finished countdown stays in the list until you remove it or start it again.

The closed island and Home have room for one, so they show the one you last added, paused or resumed. If that one has finished or been removed, they show the countdown closest to ending, then a running stopwatch. The closed island shows how many are unfinished when there's more than one.

### Calls

While you're on a call, the closed island shows the app's icon and how long it's been going, in seconds, then whole minutes, then whole hours. The hover preview and the open island show the full time. Hover to see the app's name. Press Open to switch to the app, or click anywhere else to expand the island. It works with Discord, Zoom, Teams, FaceTime, Slack, WhatsApp, Telegram, Signal, Webex and Skype. Calls in a browser are named after the meeting site: Google Meet, Microsoft Teams, Zoom, Webex, Whereby, Slack, Discord, WhatsApp or Messenger. This works in Chrome, Safari, Edge, Brave and Arc once you allow Automation. Otherwise, and when no meeting tab is found, it shows "Using the mic".

Cutout finds the site by looking through the open tabs, so it can guess wrong. If something else is using the browser's mic while a Teams tab is open, it shows as Teams. With several meeting sites open, a Google Meet link wins, then Zoom, Webex or Whereby, then Teams, then chat sites. Turn naming off with Browser Call Detection under Calls in the settings window.

macOS doesn't tell apps about each other's calls, so Cutout checks which app has the microphone open. Apart from Discord channels (below) and FaceTime names, it can't show who's on the call, and it can't mute you. The time counts from when Cutout noticed the call. A voice message or mic test lasting more than a few seconds can show as a call. Turn it off under Calls in the settings window.

#### Discord voice channels

Once connected, the preview of a Discord call shows the server's icon and name, the voice channel, who's in it and who's talking. It has buttons for mute, deafen, camera, soundboard and leaving the call. Home shows the channel too, with mute and deafen when there's room.

This uses the local connection the Discord app offers other programs on the same Mac. Discord only lets an application use it if you made that application or were added to it as a tester, so you set up your own once:

1. At [discord.com/developers/applications](https://discord.com/developers/applications), signed in with the same account as your Discord app, choose New Application.
2. On its OAuth2 page, add `http://localhost` under Redirects and save.
3. Copy the Client ID. Choose Reset Secret and copy the Client Secret.
4. In Cutout's settings, under Calls > Discord, paste both, choose Connect, and approve the window Discord shows.

Anyone you share Cutout with needs to do the same with their own account. Don't give them your Client Secret.

Camera and soundboard commands aren't in Discord's public documentation, so an update could change or block them. Discord reports the camera only when it changes, so the button isn't highlighted if the camera was already on when Cutout connected. Soundboard sounds from other servers may need Nitro. When Discord refuses something, the preview shows its reason. Discord may tie your mute and deafen settings to an app that changed them and restore them when it disconnects, so check them in Discord after quitting Cutout.

The Client Secret and sign-in tokens are stored in one Keychain item. The Client ID is an ordinary setting. Choose Remove to delete both; to revoke the approval as well, remove the app under Authorized Apps in Discord's settings.

#### Who's on a FaceTime call

During a FaceTime call, Cutout shows the person's name and Contacts photo in place of the app's name and icon. It asks for Contacts access the first time. It needs Accessibility too.

Apple has no API for this, so Cutout reads the floating call panel that macOS shows. It finds it by looking for "FaceTime" with a running call timer in the windows of Apple's calling and system processes, then looks for a contact's name on that panel. It shows nobody when the panel points to more than one person, which includes group calls. The person has to be in your Contacts, with a photo there. Without one you see their initials, even if FaceTime shows a picture they shared. The panel needs to be on screen at least once, after the timer starts. A macOS update can break this, and it could pick the wrong person, so don't rely on it to tell you who's on the line. Turn it off with FaceTime Contact under Calls in the settings window.

If it doesn't work, run `defaults write com.swondi.cutout logCallWindows -bool true` with the call panel on screen, wait a few seconds, and look in `~/Library/Logs/Cutout/calls.txt`. It lists the apps with windows floating on screen, the processes Cutout read, and how any window mentioning FaceTime is put together. Window text is swapped for placeholders. It holds only the latest look. Turn it off with `defaults delete com.swondi.cutout logCallWindows` and delete the file.

### Prompter

Paste with the Paste button or Command V, then press Start reading. Scroll by hand and the line at the reading mark lights up, or click any line to jump to it. Auto-scroll moves a line at a time at the words per minute you set. You can change the text size too.

The reading mark sits near the top of the island so your eyes stay close to the camera. The island pins itself while you read, so you can work in other apps. Popups such as notifications and volume don't appear while it's pinned. Close or unpin it when you're done. The island may show up in screen shares and recordings, so check before presenting.

### Lyrics

While Apple Music is playing, press the speech bubble button, either on the hover preview or on the Music page. The two lines, the one being sung and the next one, then show on the Music page, in the hover preview and under the closed notch. It stays on from song to song until you press the button again. The lines tuck away while the music is paused. Hovering shows the controls with the lyrics under them.

For the whole song, click the two lines on the Music page or in the hover preview. It has the same bar for moving through the song, and its lyrics button goes back to the two lines. The line being sung is highlighted and the list follows it. Click a line to jump there. Scrolling by hand pauses the following for a few seconds. This view pins itself while there are lyrics to read, so popups such as notifications and volume don't appear until you close it or unpin it.

Where the lyrics mark a stretch without singing of four seconds or more, three dots light up from left to right over its length. They only appear while that stretch is playing. A song whose lyrics don't mark one keeps the last line lit instead.

These aren't the lyrics shown in Music, because Apple doesn't make those available to other apps. They come from [LRCLIB](https://lrclib.net), a free community database, so some songs are missing, wrong or slightly off. People also add translations under a song's own name. When a good share of the matches are in a non-Latin alphabet, such as Cyrillic or Hangul, Cutout picks from those. This can't tell apart two languages that both use Latin letters. A song without timed lyrics says so. The full view shows its plain text if LRCLIB has it.

### Notifications

When macOS shows a notification banner, a copy drops down from the notch for five seconds. Rest the pointer on it to keep it there, or click it to open the item. If the macOS banner has already gone, the click opens the app instead. 
Hide System Banners is on by default. Once the island has a notification, Cutout moves the macOS banner window off screen through Accessibility, then puts it back. The notification stays in Notification Center and its sound still plays; change sounds per app under System Settings > Notifications. Alerts that wait for an answer stay on screen. The banner can flash for a moment before it moves, and banners show as usual while the island is open. Don't use Focus for this: it holds banners back, so the island gets nothing to copy.

Notifications relayed from your iPhone show a phone on the app's icon and "iPhone" beside the app's name. When the Mac doesn't have the app, Cutout looks up its icon with Apple's App Store search, and shows a phone if no app name matches closely. The match goes by name alone, so it can occasionally pick the wrong app. iPhone App Icons under Notifications turns the search off. If you click one after its banner has gone, iPhone Mirroring opens. Cutout recognises them by wording such as "from iPhone" in what the banner tells Accessibility, in English only.

If an iPhone notification isn't marked, run `defaults write com.swondi.cutout logNotificationBanners -bool true`, wait for another one, and look in `~/Library/Logs/Cutout/banners.txt`. It records how each new banner is put together and swaps the title, subtitle and body for placeholders. Other wording, including app names, stays, and so could parts of a message that macOS words differently, so read it before sharing. Turn it off with `defaults delete com.swondi.cutout logNotificationBanners` and delete the file.

Apple has no API for reading other apps' notifications. Cutout reads the banners through Accessibility, using a layout Apple doesn't document, so a macOS update can break it. Banners held back by Focus, apps set to no banners and the locked screen aren't copied. No popup appears while you're using the open island. Anyone who can see your screen can read the copy, so turn it off before screen sharing if that matters.

The closed island also animates for volume, brightness, Focus, network changes, charging, track changes, a finished timer, and alerts from Claude Code, Codex and Cursor.

Click the notch to open it. The island grows out of the notch as a dark panel, its page coming into focus as it opens. To close it, pull it up from the strip along its top or the empty part of the menu row (past halfway, or with a flick), and it blurs back into the notch. Pull it down or sideways while open and it stretches a little before springing back. Swipe sideways on it to change tracks. Turn on Open on Hover to skip the preview. The full settings window is also in the menu bar icon.

## Fan control

On the System page, switch from Monitor to Fans. The temperatures and the real fan speeds stay at the top.

| Mode | What it does |
| --- | --- |
| Auto | macOS runs the fans. |
| Manual | A slider per fan, from stopped to full speed, with Off, 25%, 50%, 75% and Max. The fans move together unless you switch Linked to Separate. It starts from whatever they're doing. |
| Curve | The fans follow a sensor: CPU average, CPU hottest, GPU average, GPU hottest or battery. A smooth curve runs through the points without overshooting them. Drag them, use + and - to add or remove them (2 to 8), or start the curve over. |

Cutout remembers the last mode that worked, along with your manual speeds or curve, and goes back to it when it opens. To have that happen after a restart, turn on Open at Login under General. Until you log in and Cutout opens, and whenever it isn't running, macOS has the fans. If you choose Auto, it stays on Auto.

Speeds on the curve are a share of each fan's maximum, and the rpm shown is for the first fan. The fans speed up as soon as the sensor rises, and only slow down once it has dropped by more than 3 degrees, so they don't keep changing pitch. The curve and sensor are remembered. Manual and Curve carry on while the island is closed.

Your Mac reports a minimum speed for each fan. Cutout lets you go below it, down to 0, but what the hardware then does depends on the chip: it may hold that speed, stop at its own minimum, or take the fan back. Check the real speed at the top. Running slow or stopped fans lets your Mac get hotter.

Quit other fan apps first, or they'll fight over the fans. Control needs an Apple silicon Mac. Apple doesn't document any of this, so a new chip or macOS update can break it.

### How it works, and what keeps it safe

Changing fan speeds needs root. The first time you pick Manual or Curve, macOS asks for an administrator password (the dialog names `osascript`). That installs a small helper, which macOS starts with the Mac from then on, so you aren't asked again. macOS may tell you a background item was added. It has to stay allowed under System Settings > General > Login Items.

| Installed file | What it is |
| --- | --- |
| `/Library/PrivilegedHelperTools/com.swondi.cutout.fanhelper` | The helper |
| `/Library/LaunchDaemons/com.swondi.cutout.fanhelper.plist` | Tells macOS to run it |

Only root can change either file. The helper only sets fan speeds, and keeps them between 0 and each fan's maximum.

- It only accepts connections from the user account that installed it. It doesn't check which program is connecting, so any app running under your account could set your fan speeds through it, including stopping them. The limits below still apply.
- It gives the fans back to macOS if Cutout quits or crashes, or says nothing for 10 seconds. Cutout also hands them back before the Mac sleeps, and takes them again after it wakes.
- If the processors average 92 degrees or more, or macOS reports serious thermal pressure, it runs the fans at full speed. Your setting comes back once they're under 82 degrees and the pressure has passed.
- If it can't read the processor temperature or can't set a fan, it returns the fans to macOS. Cutout tries three times before staying on Auto.
- If the helper is force quit or crashes while holding the fans, macOS starts it again and it gives them back.

Rebuilding Cutout keeps the installed helper. You're only asked for the password again if an update changes the helper itself. `build.sh` puts the helper inside the app, so a copy run from Xcode can use an installed helper but can't install one. The install takes whatever helper is inside the app, and since the app sits in your own build folder, other software running as you could replace that file first. Don't enter your password if the prompt appears when you didn't choose Manual or Curve.

To remove the helper, choose Auto on the Fans page and press "Remove helper". If Cutout is already gone:

```sh
sudo launchctl bootout system/com.swondi.cutout.fanhelper
sudo rm /Library/LaunchDaemons/com.swondi.cutout.fanhelper.plist /Library/PrivilegedHelperTools/com.swondi.cutout.fanhelper
```

## Password vault

Stores logins and secure notes. There's no master password and no PIN to type: you open it with **Touch ID** (or your Mac's password), a touch on a **YubiKey**, or either, whichever you set up. Open it from the Passwords page in the island, from "Passwords…" in the menu bar menu, or from Settings. Add the page to your island menu with Customize.

Setup is one screen. Pick Touch ID & Mac Password, YubiKey, or both, and press Create Vault. Touch ID opens the vault on this Mac only. A YubiKey (a USB key with FIDO2 `hmac-secret`) also works on other Macs and is the only way to open a backup somewhere else. If the key has a FIDO2 PIN, it's asked for once, while adding the key, because the key insists on it for making a credential. Unlocking afterwards is only a touch. The vault is read back and opened with each way in before it's opened for you, and the file is removed if that fails.

**There is no recovery.** If every way in is lost (the Mac is wiped or its Keychain is lost, and the YubiKey is lost, broken or reset), the contents are gone. Add both ways if you want a fallback. **Ways to Unlock…** in the vault's options menu adds or removes either one, but never the last.

Vaults from earlier versions, which used a master password and a PIN, aren't opened any more. Cutout moves them to the Trash the first time it sees one.

Cutout creates its own credential on the key, which uses none of its storage slots and leaves your other logins alone. It never resets the key or changes its settings or PIN.

**Restore from Backup…** on the setup screen needs the backup file and the YubiKey it was made with. Nothing is saved unless they open it.

### How it's protected

- Each way in produces a 32-byte secret: Touch ID releases a random one kept in this Mac's login Keychain (this Mac only, never synced), and the YubiKey produces one that only it can (FIDO2 `hmac-secret`, over USB). Either unlocks a random 256-bit vault key, which encrypts everything with AES-256-GCM in one padded block. Titles, usernames, websites and the number of items aren't readable in the file. The credential ID and the settings needed to unlock are readable, and aren't secret. Changing any of them makes unlocking fail.
- Touch ID is enforced by Cutout: it asks macOS to confirm you with Touch ID or your password, then reads the Keychain item. The item is a normal login Keychain item rather than a Secure Enclave key, which needs an Apple developer team to ship. It is still protected by the Mac's own Keychain, but software running as you that the Keychain trusts could read it without Touch ID. The YubiKey needs a physical touch.
- The vault is in `~/Library/Application Support/Cutout/Vault/`, readable only by your user account. Saves replace the file in one step and keep one earlier encrypted copy. After you delete an item, that copy still holds it until the next change. Removing a way in removes copies that open with it. It can't reach backups you exported or system backups such as Time Machine, so replace those yourself.
- It locks after 1, 5 or 15 minutes without use, when the Mac sleeps, the screen locks or the screen saver starts, when you quit, and, if it was opened with the YubiKey, when you pull the key out (you can turn that off).
- Copied passwords and usernames are marked so clipboard managers skip them, stay off Universal Clipboard and are cleared after 15, 30 or 60 seconds.
- The island never shows a password or a note. Unlocking happens in the Passwords window.
- `build.sh` signs the app with the hardened runtime, which blocks other programs from attaching a debugger or injecting code. Builds run from Xcode don't have it.
- If you rebuild without a fixed signing certificate, macOS may ask whether Cutout can use its Keychain item again. See "Keeping permissions between builds".

### What it can't protect against

- While the vault is unlocked, its contents are in Cutout's memory, and Swift gives no way to reliably wipe text. Malware running as you can log your keys, record the screen or use Accessibility to read what's shown. The Passwords window asks to be left out of screen captures, but current macOS capture tools can ignore that.
- Any app can read the clipboard in the seconds before it clears.
- Someone who can replace the vault file could put an older encrypted copy back.
- The vault as a whole hasn't been independently audited. For your most critical accounts, an audited password manager is the safer choice.
- There's no AutoFill (it needs an Apple developer team), import or one-time codes.

## Build

You need Xcode 26 or newer, and macOS 14.6 or newer to run the app.

Open `Cutout.xcodeproj` and press Run, or from Terminal:

```sh
./build.sh run
```

To make an installer, run `sh dmg.sh`. It builds the app and puts `Cutout.dmg` on your Desktop: a window with Cutout and an Applications shortcut to drag it onto. The first time, macOS asks whether Terminal may control Finder, which is how the window is laid out. With a paid Apple Developer account you can sign and notarize it so it opens on any Mac without a warning: set `DEVELOPER_ID` and `NOTARY_PROFILE` first (the top of `dmg.sh` has the steps). The icon and the disk image background are drawn by `Config/icon/make_icon.py` and live beside it.\n\nTo send a quick copy instead, run `./build.sh share`, which puts `Cutout.zip` on your Desktop. The app isn't notarized by Apple, so on their Mac it's blocked the first time: after trying to open it, they go to System Settings > Privacy & Security and click Open Anyway. They need macOS 14.6 or newer. The fan helper is only built for the kind of Mac you build on. Your vault, settings and clipboard history aren't part of the app.

`build.sh` first runs the password vault's tests (`Tests/VaultTests`) and stops if any fails. They check the encryption against published and independently generated results, and run the security key steps against a pretend key. They don't touch your real key or vault. An Xcode Run uses a Debug build, where unlocking is much slower.

The first build needs internet access so Xcode can fetch the `mediaremote-adapter` package.

The Xcode project signs the app to run locally, with no developer team.

### Keeping permissions between builds

With that default signature, macOS treats each rebuild as a new app. Accessibility can then look switched on in System Settings while the new build doesn't have it. `build.sh` fixes this by re-signing the app with a certificate named "Cutout Dev", or with your Apple Development certificate. This only applies to builds made with `build.sh`. For builds run from Xcode, choose your team under Signing & Capabilities.

If the script finds neither, make one once: open Keychain Access, choose Keychain Access > Certificate Assistant > Create a Certificate, name it `Cutout Dev`, keep Self-Signed Root, set the type to Code Signing and create it. If macOS asks whether `codesign` can use the key, choose Always Allow.

After switching to a fixed certificate, clear the old entry once, then open Cutout and allow it again:

```sh
tccutil reset Accessibility com.swondi.cutout
```

## Permissions

| Prompt | Why |
| --- | --- |
| Bluetooth | Device list and connection popups |
| System audio recording | Lets the music bars follow what's playing. Asked the first time music plays with the bars on. If they stay flat, allow Cutout under Privacy & Security > Screen & System Audio Recording. |
| Accessibility | Copying notification banners onto the island and moving the macOS ones out of the way. Turn off "Notifications" if you don't want it. Also used to check whether a video in a browser is full screen. |
| Contacts | The photo of the person on a FaceTime call. Asked during your first FaceTime call. |
| Calendar | Your next events on Home. Only asked after you click "Show my events". |
| Input Monitoring | Normally not needed for the YubiKey, because only its FIDO interface is opened. If unlocking says Cutout couldn't open the key, allow it here. |
| Camera | The mirror on Home. Only asked when you open it. |
| Desktop, Documents or Downloads folder | Watching wherever your screenshots are saved |
| Automation (your browser) | Finding the meeting tab while the browser is using the mic |
| Administrator password | Installing the fan helper, the first time you pick Manual or Curve, and removing it. Reading temperatures and speeds doesn't need it. |
| Automation (Music, Spotify) | Shuffle and the previous-song button in Apple Music, asked the first time you open the Music page while it is the player. Also the playback buttons for Music or Spotify while macOS's media commands go to another app, asked when you first press one. |
| Automation (Spotify) | Shuffle control, only if you turn on the AppleScript option |
| Paste from other apps | Newer macOS versions may ask before an app reads the clipboard. If it keeps asking, set Cutout to Allow under System Settings > Privacy & Security. |

Volume and brightness animations react to the media keys. If they don't show up, check whether Cutout is listed under Privacy & Security > Input Monitoring or Accessibility and enable it.

## Privacy

- Temperatures and fan speeds come from the Mac's System Management Controller, which Apple doesn't document. Each temperature is an average of the sensors that open-source tools identify for that part, so it may not match other apps exactly. A new chip or macOS update can break these readings.
- Clipboard text that looks like a password, card or Social Security number, private key or access token is kept in memory only. It's never written to disk, even with "Keep history after quitting" on, can't be searched, and is removed after 15 minutes or when the screen locks unless you change that. Under Features > Sensitive Information you can also choose not to save it at all, in which case the island says so and links to the setting. Spotting it is a best guess from the shape of the text, so it misses some things and flags some harmless text. What you copy still reaches the system clipboard, so pasting works as usual.
- Clipboard history stays in memory and is gone when you quit. If you turn on "Keep history after quitting", it's written unencrypted to `~/Library/Application Support/Cutout/clipboard.json`, readable by your user account only. Turning the option off deletes the file.
- Items that password managers mark as concealed or temporary are skipped. Apps that don't set those markers will be recorded, so use the pause button when you need it.
- Cutout never moves or deletes your own screenshots. The only ones it deletes are the clipboard ones it saved itself, in its own folder, after the time you chose.
- The Prompter text is saved on your Mac, unencrypted, until you press Clear.
- Notification text is shown and then forgotten. It isn't saved, logged or sent anywhere. The troubleshooting log under Notifications is off unless you turn it on. Accessibility is a broad permission, and Cutout uses it to read the banners, move them off screen, and click one when you click its copy.
- With "Get icons for iPhone apps" on (the default), Apple's App Store search receives the name of each iPhone app that sends a notification and isn't found on the Mac, along with your Mac's region. As with any request, Apple also sees your IP address. Each name is searched once each time Cutout runs, unless the request fails, and icons aren't saved to disk. Nothing else from the notification is sent.
- While lyrics are switched on and Apple Music has a song up, or the full lyrics view is open, LRCLIB receives the song's title, artist, album and length, including for later songs that play. As with any request, it also sees your IP address. Nothing is sent otherwise. The lyrics of the last 15 songs are saved for up to 30 days in `~/Library/Caches/com.swondi.cutout/lyrics.json`, so playing one again doesn't send anything.
- During a FaceTime call, with "Show who's on a FaceTime call" on, Cutout reads window text from Apple's calling and system processes, including any notifications showing at the time, to find the call panel, and reads your contacts' names to recognise the caller. This happens on your Mac. The names are held in memory while the call lasts, and nothing is saved or sent. Anyone who can see your screen can see who you're talking to.
- To show calls, Cutout asks macOS which apps are using the microphone. It never reads the audio.
- With Discord controls set up, Cutout talks to the Discord app on your Mac about the voice channel you're in. It signs in through discord.com, sending your application's Client ID and Secret, and downloads server icons and avatars from Discord. Channel and member details stay in memory. It doesn't ask for access to your messages.
- To name a browser call, Cutout reads that browser's tab addresses and titles while it's using the mic. This can include private windows. The matching site and meeting title stay in memory until the call ends. Nothing else from the list is kept, and nothing is saved or sent.
- For the music bars, Cutout measures everything the Mac is playing, only while music plays. The sound is analyzed in memory and never saved or sent. macOS may show a recording indicator while this runs. Turn off "Bars follow the music" to stop it.
- The shelf only remembers where files are. Removing something from it leaves the file alone.
- The camera runs only while the mirror is open. Nothing is recorded.
- Calendar events are read on your Mac to show them on Home or the closed island, and aren't stored or sent anywhere.
- Weather sends your chosen city's coordinates to Open-Meteo, and city search sends what you type. Cutout doesn't ask for your location.
- Agent hooks are only installed when you click Install. They edit that tool's config file and add a script under `~/Library/Application Support/Cutout/bin`. Use "View config" to see the entries first.

## Limitations

- Keeping the island still, now playing, brightness, Focus and accessory battery levels depend on private or undocumented macOS interfaces. A macOS update can break them, and apps using them can't go on the Mac App Store.
- Some Bluetooth LE devices don't appear in the paired device list, and many don't report a battery level.
- LRCLIB's lyrics are contributed by its community, and its API docs don't state licensing terms for them. If you sell or commercially distribute Cutout, check that you have the right to show them.
- Open-Meteo's free API is meant for non-commercial use. If you sell or commercially distribute Cutout, check their terms and get an API key.
- Hiding banners relies on undocumented Notification Center behavior. If a banner or Notification Center ever goes missing, turn off "Hide the macOS banner" and run `killall NotificationCenter`.
- The bars react to all system audio, so other sounds show up in them too.
- Timers don't survive quitting Cutout.
- There's no app icon yet.

## Left out from Notchly

Auto updates (Sparkle), the lock screen player, and hiding in every full screen app. Cutout only hides for [full-screen video](#full-screen-video). The Codex and Cursor logos are replaced with system symbols.

## Project layout

```
Cutout/
  App/        launch, window, menu bar
  Island/     state controller, layout, shape, panel views
  Features/   one folder per new tool
  Managers/   music, battery, brightness, Focus, network, agent hooks
  Settings/   the settings window: shared Components, one file per page in Pages
  Views/
Tests/        the password vault's tests, run by build.sh
Addons/       the add-ons (Spotlight, Fans), each built by addons.sh; Fans carries the helper that runs as root
```

Credits and licenses are in `NOTICE.md`.
