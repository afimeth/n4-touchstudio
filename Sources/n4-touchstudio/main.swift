import AppKit

let args = CommandLine.arguments
if args.count >= 4, args[1] == "--replay" {
    try await replay(args[2], args[3], clean: args.contains("--clean"))
} else {
    let app = NSApplication.shared
    let delegate = App()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    app.run()
}
