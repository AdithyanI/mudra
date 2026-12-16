import AppKit

#if EVAL
// The eval build replays recordings instead of starting the app: see scripts/eval.sh.
if CommandLine.arguments.count > 1, CommandLine.arguments[1] == "--eval" {
    Eval.run(Array(CommandLine.arguments.dropFirst(2)))
    exit(0)
}
#endif

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
