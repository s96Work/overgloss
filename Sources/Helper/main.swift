#if os(macOS)
import Foundation

// The helper: a separate process in the App Sandbox without any network right. It hosts the C and
// C++ libraries that read text from the screen. Tesseract joins llama.cpp here in phase 2b.

Shared.watchMemory()
let delegate = ConnectionDelegate()
let listener = NSXPCListener.service()
listener.delegate = delegate
listener.resume()
#endif
