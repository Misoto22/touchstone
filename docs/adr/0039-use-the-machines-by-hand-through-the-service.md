# Use the Machines by Hand Through the Service

The owner wants to see and use the screens of their Macs, and to have a terminal on every machine, from the phone and without delay. Some programs, such as the desktop control of ChatGPT, have no interface of their own and can only be reached through the screen.

**Both go over one WebSocket each, through the service that is there already.** The phone signs in once, through Tailscale, and no machine opens another port. Other machines are reached through the SSH connection that the service shares between its commands. A web page is refused by its `Origin`.

**The screen is a film and not a row of pictures.** ScreenCaptureKit and the video chip of the Mac make H.264 without waiting for later pictures. The phone says which picture it has shown. No more than a few are on their way at any time, and the next is made only when there is room, so that a slow network gives fewer pictures but never late ones.

**A small app on the Mac does it, with a name of its own.** macOS gives the right to record the screen and to move the pointer to an app. Given to the terminal or to Python, it would hold for everything that runs in them. The app is built from source on the Mac that runs the service, copied to other Macs when their screen is first opened, answers only on its own machine and only to who knows a key made for that start, and ends after ten minutes without anybody. Only the owner can allow it, at each Mac. It is signed with the Apple Development certificate of its owner where there is one, and what was allowed then holds for later versions too. Without one it has to be allowed again whenever it changes.

**One finger is for the Mac, two are for the picture.** A list on the Mac follows one finger and rolls on when it leaves, as it would under a trackpad. Two fingers move the picture and make it larger, or make larger what is open on the Mac, as chosen. Both at once got in each other's way. macOS 27 knows direct touch only from Sidecar and lets no other program send it, so what the Mac gets is scrolling with the phases of a trackpad, and Command with plus and minus.

**What is wrong has a number.** The app shows how long the line takes, and when something fails a code that is the same in every language: 101 to 103 for the way there, 200 to 204 for the Mac, 301 to 304 for what macOS allows. It connects again by itself, at most eight seconds apart.

**The terminal lives in `tmux` where that exists.** A phone loses its connection whenever it sleeps. What runs goes on, and the next connection finds it as it was.

**Both are off until the owner turns them on**, since either has all rights of the account there. The audit holds who opened what and when, never what was typed, which may be a secret.

**Claude uses Chrome through its own extension.** A session may be begun with it, which is a switch for each session. That needs no right to the screen, and leaves what the extension asks to the extension.
