import AppKit

#if DEVTOOLS
// Development build only: line-buffer stdout so --debug output shows up promptly even when piped.
setvbuf(stdout, nil, _IOLBF, 0)
let launchOptions = LaunchOptions(arguments: CommandLine.arguments)
#else
let launchOptions = LaunchOptions()
#endif
let appController = AppController(options: launchOptions)
let application = NSApplication.shared
application.setActivationPolicy(.accessory)
application.delegate = appController
application.run()
