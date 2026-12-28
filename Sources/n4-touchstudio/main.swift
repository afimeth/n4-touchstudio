import AppKit
import StudioCore

let args = CommandLine.arguments
extension Instrument { static var asked: Instrument { CommandLine.arguments.contains("--violin") ? .violin : CommandLine.arguments.contains("--keys") ? .keys : .guitar } }
if args.count >= 4, args[1] == "--replay" {
    try await replay(args[2], args[3], clean: args.contains("--clean"), in3D: args.contains("--3d"), byFinger: args.contains("--fingers"), flat: args.contains("--flat"), Instrument.asked)
} else if args.count >= 3, args[1] == "--score" {
    try await score(args[2])
} else if args.count >= 4, args[1] == "--hands3d" {
    try await hands3d(args[2], args[3])
} else if args.count >= 5, args[1] == "--sheet", let n = Int(args[3]) {
    try await sheetPicture(args[2], n, args[4])
} else if args.count >= 3, args[1] == "--guitar", #available(macOS 15, *) {
    let v = args.filter { !["--left", "--violin", "--keys"].contains($0) }
    await guitarPicture(v[2], turn: v.count > 3 ? Double(v[3]) ?? 0 : 0, room: v.count > 4 ? v[4] : nil, left: args.contains("--left"), Instrument.asked)
} else {
    let app = NSApplication.shared
    let delegate = App()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    app.run()
}
