<img src="docs/banner.png" width="100%" alt="Demo Better">

# Demo Better

A screen recorder for Mac that puts your face in a small bubble on the screen while you talk. Record a walkthrough, send the video, and get on with your day. It's free and open source, and recording works without an account or an internet connection.

<img src="docs/demo.webp" width="100%" alt="A walkthrough being recorded with a face bubble in the corner, ending with a link to share.">

## A closer look

The website, names and links in these pictures are made up.

<table>
<tr>
<td width="50%" valign="top"><strong>Pick what to record</strong><br><br><img src="docs/record.png" width="100%" alt="The Record tab with pictures of each screen and window"><br><br>The whole screen, one window, or an area you draw.</td>
<td width="50%" valign="top"><strong>Find your videos</strong><br><br><img src="docs/recordings.png" width="100%" alt="The Recordings tab with two videos"><br><br>Open a recording, or see whether someone watched it.</td>
</tr>
</table>

<p align="center"><img src="docs/link.png" width="60%" alt="A small panel that says Link ready"><br>With your own sharing server, each video can get a link. This part is optional.</p>

## What it does

- Record your whole screen, one window, or an area you draw. Your camera shows in a bubble you can drag, resize and reshape.
- Press Control+Option+R from anywhere to start. A 3-2-1 countdown runs, then it records. Press the same keys to stop and save. Escape during the countdown cancels.
- Pick your camera and microphone on the Record tab. You can pause a take and carry on, and the file has no gap where you paused.
- Each recording is an ordinary .mp4 file in `Movies/Demo Better` in your home folder. The Recordings tab lists them, newest first, with Open and Show in Finder buttons.
- Optional: share links. If you run a small sharing server of your own (see below), Demo Better can upload a copy of a video and give you a link to a page that plays it. The Recordings tab then shows whether the person watched. Without a server, none of this appears, and nothing leaves your Mac.

The first time you open it, Demo Better turns on Start at login, so the shortcut is ready when you need it. It starts quietly with no window. You can switch that off in Settings and it stays off.

## Install

You don't need to know how to code. It takes about ten minutes, most of it waiting on Apple's download.

1. Check your Mac's version: Apple menu, then About This Mac. You need macOS 26 or newer.
2. Open Terminal (in Applications, inside the Utilities folder).
3. Paste this line and press Return, then click Install on the box that comes up. It installs Apple's free developer tools, which is how Demo Better gets built on your Mac. Wait for it to finish.

   ```
   xcode-select --install
   ```

4. Paste these lines into Terminal one at a time, pressing Return after each. The last one opens the app.

   ```
   git clone https://github.com/dobetterplus/demo-better.git
   cd demo-better
   ./build.sh --install
   open "/Applications/Demo Better.app"
   ```

Demo Better is now in your Applications folder.

## First run

Demo Better asks for three permissions the first time you record. Allow each one.

1. Camera, for the face bubble.
2. Microphone, for your voice.
3. Screen Recording, so it can see your screen. If macOS says you need to quit and reopen the app after you allow it, do that. You can also turn it on yourself in System Settings, under Privacy & Security, in the Screen Recording list.

The shortcut works without Accessibility permission.

If a permission box was dismissed by accident and the app now can't see your camera or screen, run this in Terminal from the `demo-better` folder, then record again and allow each box:

```
./build.sh --reset-permissions
```

Click Demo Better in the Dock to open its window. The Record tab is where you choose what to capture and press Record. Recordings has your videos. Settings has the shortcut, the start-at-login switch, the save folder and the sharing status.

## Update

To get the newest version, open Terminal and paste:

```
cd demo-better && git pull && ./build.sh --install
```

Then quit Demo Better and open it again. If macOS asks for the permissions again, allow them (the three permissions above).

## Optional: share links

This part is for people who want to send a link instead of a video file. It needs a free Cloudflare account and about half an hour. Skip it if you only want to record.

Sharing works like this. After you stop a recording, a small box asks who the video is for. Type a name and press Return. Demo Better makes a smaller copy of the video, uploads it to your own server, and puts a link on your clipboard. The link opens a plain page with the video on it. The page isn't listed in search engines. From the Recordings tab you can copy the link again, open it, see whether it was watched, or take it down. If you'd rather keep a recording to yourself, click Just save it in that box.

1. Set up the server by following [`server/README.md`](server/README.md). It ends with two things: the server's web address and a secret key.
2. Open Demo Better, go to Settings, and click Open settings folder. Make two plain text files in it:
   - `demo-server`, holding the address on one line (for example `https://demo-better-share.pages.dev`)
   - `demo-key`, holding the key on one line
3. Quit Demo Better and open it again. The Sharing links card in Settings now says On.

If either file is missing or the address is wrong, the app acts as a plain recorder.

## Where things are kept

- Recordings: `~/Movies/Demo Better/`
- Share links, the server address and the key: `~/Library/Application Support/Demo Better/`
- Web copies made for uploading: `~/Library/Caches/Demo Better/`

## For developers

Demo Better uses only Apple frameworks (ScreenCaptureKit, AVFoundation, SwiftUI) and no outside packages. `swift build -c release` builds it. `./build.sh` alone builds `build/Demo Better.app` without installing it.

`build.sh` signs the app with a local certificate named "Notetaker Local Signing" if you have one, and signs ad hoc if you don't. With ad hoc signing, macOS may ask for permissions again after each rebuild. The bundle ID is `com.chriscordon.demobetter`. If you fork the app, change it in `build.sh`, and in the label strings in `Sources/DemoBetter/Recorder.swift`, `Windows.swift` and `Support.swift`.

Checks you can run without a screen or any permission:

- `.build/release/DemoBetter --selftest` tests the output-size math.
- `.build/release/DemoBetter --selftest --webcopy some-recording.mp4` also makes an upload copy of that file and checks its size and shape. Nothing is uploaded.
- `.build/release/DemoBetter --selftest --snapshot some-folder` draws each tab into PNG files.

The sharing server in `server/` is a Cloudflare Pages project: a handful of functions, one key-value store and one storage bucket. The app talks to it with a shared key in the `x-demo-key` header. To try it on your own machine, put `DEMO_KEY=anything` in `server/.dev.vars` and run `npx wrangler pages dev public` from the `server` folder.

## License

The code is MIT licensed (see `LICENSE`). The Sora fonts in `Resources/Fonts` are under the SIL Open Font License (see `Resources/Fonts/OFL.txt`).

The DoBetter name, logo and app icons (including `Resources/AppIcon.icns`, `icon/icon-art.swift` and the two `DoBetterLogo` images) are not covered by the license. Please don't use them in your own releases.
