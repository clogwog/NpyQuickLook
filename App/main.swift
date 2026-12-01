import AppKit

// Host app for the Quick Look extension. It only needs to exist (and be launched once)
// so macOS registers the .npy/.npz types and the preview extension.
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let alert = NSAlert()
alert.messageText = "NumPy Quick Look is installed"
alert.informativeText = "Select a .npy or .npz file in Finder and press Space."
alert.runModal()
