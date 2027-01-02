# The Mac App Manages Its Own Computer

Setting Touchstone up meant a terminal and three kinds of files. The phone cannot help with that: it reaches the computer only once all of it works. A Mac app is there before the service is.

**The Mac app has the pages of the phone and the settings of its computer.** Pages come from the same source, `apps/ios/Sources`. What a system does in its own way lies in `Phone` and `Mac` under the same names, so that a page does not ask where it is.

**Settings go through a command, not through the service.** `touchstone panel` reads and changes them on the computer itself. It answers also while the service is down, which is when it is needed most, and nothing that changes permissions can be asked for over the network.

**Python stays the owner of every settings file.** The command checks a change with the same records that the service reads, writes all of it or nothing, and edits only the lines that change: comments and order are the owner's. What it cannot edit safely it refuses, and names the file.

**A project's own `touchstone.toml` is only shown.** It is part of that project, and changes there with a pull request.

**Permissions of macOS are only opened.** Recording the screen and using the pointer are granted by the person at the Mac. The app says what is missing and opens the right page.
