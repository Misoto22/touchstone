# Simulators in Their Real Shell

A simulator was drawn as a rounded rectangle, the same for every model. Xcode has the outside of every device it simulates, with its buttons and the exact shape of its screen.

**The service puts the picture together on the machine that has the simulators.** A small program in `control/shell` reads the drawings that came with that Xcode, cuts the screen out with the mask of the model, and says where in the picture the screen is. That is done once for each kind of device and kept in the state directory. A new Xcode starts afresh.

**The drawings are Apple's and stay where they are.** None of them is in this repository or in the apps. They go only to who may ask the service.

**Nobody waits for it.** Until a picture is there, and for what Xcode draws nothing around, such as a TV, the app shows an outline of its kind.

**The full screen has no shell.** There the screen itself matters, and every point of it is needed for fingers.
