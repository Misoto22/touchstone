# Panes on a Desk

The Mac app had one page and at most one beside it. Who follows several sessions needs more of them in sight, and wants to put them where they please, as windows are put in Windows.

**The desk is a tree, and the tree is a value.** `PaneTree` says which pane lies where: splits across or down, each part with its share. Splitting, moving, closing, the lines between panes, the layouts and what the keys do are functions of that value, without a view, and are tested as such. It is written down with the pages of each pane, and a desk that cannot be read, or not wholly, leaves what it can: a page that is not known ends the way in its pane, a pane without pages is gone.

- A list of columns, each with rows, was simpler, but one cannot put a pane along all of the lower edge in it.
- Free windows that overlap, inside of the window, were the third choice. macOS does that already, and a session can have a window of its own.

**A pane is made once and then only moved.** All panes lie in one flat stack, each by its number, and the tree only gives them their frames. Nested stacks, as the tree suggests, would make a page anew each time it changes its parent: what was typed and how far one had read would be lost.

**AppKit places the panes, and Core Animation moves them.** SwiftUI works out the whole window again for each picture in which something moves. So the window is one view of AppKit (`Floor`) with the sidebar and a field of panes, and each page is in a hosting view of its own (`PaneHost`). What is in the hand is placed at once; what moves by itself has an additive spring on its layer, which runs outside of the app, goes on evenly while a page is laid out, and can be turned to another goal on its way. The price is that such a view starts with nothing of its surroundings: what the window gives to its pages is given there a second time. And SwiftUI does not hear of a state that is changed while AppKit lays out the window: `PaneAround` changes it right afterwards.

**Edges first, pages after.** To lay out one page takes longer than a picture may, and only the main thread can do it. So the edges follow the hand in every picture, and the pages take turns behind them: now and then while the hand is slow, one for each picture once it stops. Until then a page is cut off, or there is paper beside it. New line breaks melt into the old ones. This holds for the edge of the sidebar and of the window as well.

**A long history is not there while it is far away.** The rows of a session stand in a plain stack, since a lazy one puts its last rows in the wrong place. Each of them cost something for every word that was written and every line that was moved. `Sight` keeps only the rows near to what is seen and the room of the others, and fewer still while an edge is moved.

**What is not seen sleeps.** A pane behind another one, in a narrow window or behind the one that fills the desk, is told that the scene is in the background. What reads and draws by time already stops for that.

**The pointer is followed by the app, not by the dragging of the system.** That one does not tell where something was let go outside of the app, flies things back that had landed, and begins with a picture of a page. `Carry` follows the events itself: over the desk it shows what would be taken, outside of all windows a session gets its own window there.

**The open part of the app is a pane as well**, with the number 0. The sidebar changes what is in it. It can be closed, and comes back when one goes to a part. The phone knows nothing of all this: it has one page, and the names that shared code asks for answer so.

What this does not do: panes are not shared between two windows, and a window of its own holds one session.
