#if os(macOS)
import Foundation

// The helper: a separate process in the App Sandbox without any network right. It hosts the C and
// C++ libraries that work on what is on the screen: llama.cpp and Tesseract.

Shared.watchMemory()
let delegate = ConnectionDelegate()
let listener = NSXPCListener.service()
listener.delegate = delegate
listener.resume()
#endif
