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
  | `live`   | Sends the link to watch the camera live |
  | `arm`    | Starts watching (no delay) |
  | `disarm` | Stops watching, camera off |
  | `help`   | Lists the commands |

- **Live video** in your iPhone's browser, from anywhere, through Tailscale (a free private network between
  your devices). The page also has Arm / Disarm and Photo buttons. Only your Tailscale devices can open it,
  and the link carries a secret key.
- **Remote control of the whole Mac** from your MacBook: Screen Sharing and SSH, through Tailscale.
- **Ignored areas**: paint over curtains, windows or a TV in **Show Camera…** so they never trigger alerts.
- **Daily status** at 20:00 while armed, so you know it is still running. Optional offline alert through
  a free service such as healthchecks.io (Settings > Live view and remote access).
- **Power cut alert** (MacBook): tells you when the Mac switches to battery, when power comes back, and when the battery gets low.
- **Restart safe**: opens at login and, if it was watching, starts watching again after a restart and tells you.
- **Keeps the Mac awake** so it stays reachable (the screen can turn off, that is fine).
- Photos and clips are kept in `Pictures/Vigie`, oldest deleted first above 2 GB (you can change this).

## Quick start on the home Mac (5 minutes)

**1. Install.** Open **Terminal** (Cmd + Space, type `Terminal`, press Enter), paste this line and press Enter:

```bash
curl -fsSL https://raw.githubusercontent.com/Hichems0/vigie/main/install.sh | bash
```

It installs Vigie and Tailscale (it asks for the Mac's password), then asks whether to turn on
Screen Sharing and SSH: press Enter for yes. You can close Terminal afterwards.

**2. Tailscale.** Click the Tailscale icon in the menu bar (top right) and log in. If macOS asks to allow
a VPN configuration or a system extension, allow it. On your **iPhone**, install **Tailscale** from the
App Store and log in with the same account. Do the same on the MacBook you travel with.

**3. Follow the Vigie window.** It has 4 steps:

1. Type your iPhone number, click **Send Test**. When macOS asks to use the **camera** and to
   **control Messages**, click **Allow / OK**. Your iPhone gets a text and a photo.
2. *Optional:* **Allow…** lets you text commands (`photo`, `live`…) to the Mac. Drag Vigie from the
   Finder window into the Full Disk Access list and switch it on.
3. *Optional:* **Send the Live Link to My Phone**. Open it on the iPhone (Tailscale on) to watch live.
4. Click **Start Watching**. You have 1 minute to leave the room.

**4. Leave the Mac plugged in, lid open.** The screen can be dark or locked. Done.

## From your holiday

- **Watch live**: open the live link on your iPhone with Tailscale switched on (or text `live` to get it again).
- **Control the home Mac** from your MacBook (Tailscale on): Finder > Go > Connect to Server, type
  `vnc://` followed by the home Mac's Tailscale address (shown in the Tailscale menu, starts with 100.),
  then log in with the home Mac's user name and password. SSH: `ssh user@100.x.y.z`.

The home Mac must be signed in to Messages with your Apple account (it normally is).
To update later, run the same Terminal line again.

## Good to know

- Closing a MacBook's lid puts it to sleep: no camera. Keep it open.
- Vigie keeps the Mac awake by itself while watching. You can lock the screen (Ctrl + Cmd + Q). Do not log out or quit Vigie.
- Best check before you go: after Start Watching, walk back into the room. You should get the alert, the photo and the clip. Then text `status` from your phone.
- Desktop Mac (iMac, Mac mini): System Settings > Energy > **Start up automatically after a power failure**: on.
- **Show Camera…** in the menu bar shows what Vigie sees, with moving areas in red, and a slider to make it more or less sensitive.

## Troubleshooting

- **Phone gets the messages but does not notify**: in the iPhone's Messages conversation with yourself, check that
  notifications are not muted (tap the name at the top, "Hide Alerts" must be off). If it still does not notify,
  type another number or Apple ID email in **Send alerts to** (a family member, or a second Apple ID you are signed in to on the phone).
- **"Vigie may not control Messages"**: System Settings > Privacy & Security > Automation > Vigie > switch on **Messages**.
- **Camera access is off**: System Settings > Privacy & Security > Camera > switch on **Vigie**.
- **Live link does not open**: Tailscale must be on, on the iPhone, and logged in to the same account as the home Mac.
  Text `live` to get the current link.
- **Remote commands do nothing**: check Full Disk Access (step 2 of the setup window, menu > Setup Assistant…) and send the command alone, for example just `photo`.
- **After a power cut the Mac did not come back**: if FileVault is on, a Mac that fully shut down waits for your password
  before macOS starts, so Vigie cannot start. A MacBook on battery usually survives short cuts.
- After installing a new version, macOS may ask for the camera and Messages permissions again.

## Build from source

Needs only the Xcode Command Line Tools (`xcode-select --install`).

```bash
./build.sh        # builds build/Vigie.app and dist/Vigie.zip (Apple Silicon + Intel)
./tests/run.sh    # self-test: motion detection, ignored areas, clip, snapshot, commands, live server
```

How it works, in short: the camera frames are reduced to a 64-column grid of brightness values and compared with a
slowly updated picture of the empty room. A global light change (clouds, a lamp) is removed before comparing, and a
lone changed square is ignored as noise. When enough of the image changes for about 0.3 s, Vigie saves a photo,
records a clip and sends them through the Messages app.
