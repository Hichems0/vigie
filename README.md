# Vigie

Vigie turns a Mac you leave at home into a security camera. It lives in the menu bar and
watches the room with the Mac's camera. When something moves, it sends you an **iMessage
with a photo, then a short video clip**. You can also text it commands from your iPhone,
for example `photo` to see the room right now.

It is a small native app (about 1.5 MB, no dependencies) and runs on Apple Silicon and
Intel Macs with macOS 13 Ventura or newer.

## What it does

- **Motion alerts**: an iMessage with a photo, then a video clip (10 s by default).
  At most one alert every 2 minutes (you can change this), with a count of the extra motion seen in between.
- **Remote commands**: from your phone, send one word in the conversation where the alerts arrive:

  | Command  | What happens |
  |----------|--------------|
  | `status` | Watching or not, motion today, power, free disk |
  | `photo`  | Takes a photo now and sends it |
  | `video`  | Records a clip now and sends it |
  | `arm`    | Starts watching (no delay) |
  | `disarm` | Stops watching, camera off |
  | `help`   | Lists the commands |

- **Daily status** at 20:00 while armed, so you know it is still running.
- **Power cut alert** (MacBook): tells you when the Mac switches to battery, when power comes back, and when the battery gets low.
- **Restart safe**: opens at login and, if it was watching, starts watching again after a restart and tells you.
- **Keeps the Mac awake** while watching (the screen can turn off, that is fine).
- Photos and clips are kept in `Pictures/Vigie`, oldest deleted first above 2 GB (you can change this).

## Install on the home Mac

1. On the home Mac, open **https://github.com/Hichems0/vigie/releases/latest** (sign in to GitHub: the repo is private) and download **Vigie.zip**.
   You can also just AirDrop `Vigie.zip` from your other Mac.
2. Double-click the zip, then drag **Vigie** into **Applications**.
3. Open Vigie. The app is not signed by Apple, so macOS blocks it the first time:
   go to **System Settings > Privacy & Security**, scroll down, click **Open Anyway** next to the Vigie message.
   (Or run this once in Terminal: `xattr -dr com.apple.quarantine /Applications/Vigie.app`)

A camera icon appears in the menu bar and the Settings window opens.

## First setup (about 10 minutes, at home)

1. **Messages**: open the Messages app on the home Mac and check it is signed in with your Apple account (Messages > Settings > iMessage).
2. **Recipient**: in Vigie Settings, type your iPhone number in **Send alerts to** (for example `+33 6 12 34 56 78`).
3. Click **Send Test Message**. macOS asks two things, answer **Allow / OK** to both:
   - Vigie wants to use the **camera**
   - Vigie wants to **control Messages** (this is how it sends the iMessages)

   Your iPhone should get a text and a photo. Check that it **buzzes** (shows a notification):
   since the Mac sends from your own Apple account to your own number, the message lands in the
   conversation with yourself. If your phone shows it but does not notify you, see Troubleshooting.
4. **Remote commands**: Settings > Remote commands > **Open Full Disk Access Settings**, click **+**,
   pick **Vigie** in Applications, switch it on, then quit Vigie (menu > Quit) and open it again.
   The row should then say "Reading Messages: OK". (Vigie needs this to read the commands you send; it only
   looks at one-word messages in the conversation with the alert number.)
5. **Aim and tune**: menu > **Show Camera…**. Point the Mac at the room. Red squares show what Vigie sees as
   movement. Walk in front: the motion value must go above the threshold. Sit still: it must stay below.
   Move the slider if needed (lower = more sensitive).

## Before you leave

- [ ] Mac **plugged in**, **lid open** (closing a MacBook's lid puts it to sleep, so no camera). You can turn the screen brightness down to zero.
- [ ] Wi-Fi works (alerts need internet).
- [ ] MacBook: System Settings > Battery > Options > **Prevent automatic sleeping on power adapter when the display is off**: on (Vigie already keeps the Mac awake; this is a second safety).
- [ ] Desktop Mac (iMac, Mac mini): System Settings > Energy > **Start up automatically after a power failure**: on.
- [ ] Rehearsal: menu > **Arm**, lock the screen (Ctrl + Cmd + Q), leave, walk back in after the delay. You should get the alert, the photo and the clip. Then text `status` and `photo` from your phone.
- [ ] Menu > **Arm** for real. You have 1 minute (changeable in Settings) to leave the room.

You can lock the screen while Vigie watches. Do not log out and do not quit Vigie.

## Troubleshooting

- **Phone gets the messages but does not notify**: in the iPhone's Messages conversation with yourself, check that
  notifications are not muted (tap the name at the top, "Hide Alerts" must be off). If it still does not notify,
  type another number or Apple ID email in **Send alerts to** (a family member, or a second Apple ID you are signed in to on the phone).
- **"Vigie may not control Messages"**: System Settings > Privacy & Security > Automation > Vigie > switch on **Messages**.
- **Camera access is off**: System Settings > Privacy & Security > Camera > switch on **Vigie**.
- **Remote commands do nothing**: check Full Disk Access (setup step 4) and send the command alone, for example just `photo`.
- **After a power cut the Mac did not come back**: if FileVault is on, a Mac that fully shut down waits for your password
  before macOS starts, so Vigie cannot start. A MacBook on battery usually survives short cuts.
- After installing a new version, macOS may ask for the camera and Messages permissions again.

## Build from source

Needs only the Xcode Command Line Tools (`xcode-select --install`).

```bash
./build.sh        # builds build/Vigie.app and dist/Vigie.zip (Apple Silicon + Intel)
./tests/run.sh    # self-test with synthetic frames (motion detection, clip, snapshot, commands)
```

How it works, in short: the camera frames are reduced to a 64-column grid of brightness values and compared with a
slowly updated picture of the empty room. A global light change (clouds, a lamp) is removed before comparing, and a
lone changed square is ignored as noise. When enough of the image changes for about 0.3 s, Vigie saves a photo,
records a clip and sends them through the Messages app.
