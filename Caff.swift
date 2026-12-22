import SwiftUI

/// Runs `/usr/bin/caffeinate` as a child process and tracks the time left.
@MainActor
final class Caffeinator: ObservableObject {
    /// Durations offered in the menu, in minutes. 0 means "until turned off".
    static let durations = [15, 30, 60, 120, 240, 480, 0]

    @Published private(set) var isOn = false
    @Published private(set) var endDate: Date?
    @Published var minutes: Int {
        didSet {
            UserDefaults.standard.set(minutes, forKey: "minutes")
            if isOn { start() }  // restart with the new duration
        }
    }

    private var process: Process?

    init() {
        let saved = UserDefaults.standard.object(forKey: "minutes") as? Int
        minutes = saved ?? 60
        if CommandLine.arguments.contains("--on") { start() }
    }

    func start() {
        stop()

        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/caffeinate")
        // -d: keep display awake, -i: prevent idle sleep,
        // -w: exit when this app exits, so a crash never leaves it running.
        var args = ["-di", "-w", "\(getpid())"]
        if minutes > 0 { args += ["-t", "\(minutes * 60)"] }
        p.arguments = args
        p.terminationHandler = { [weak self] finished in
            Task { @MainActor in
                guard let self, self.process === finished else { return }
                self.clear()
            }
        }

        do {
            try p.run()
        } catch {
            NSLog("Caff: could not start caffeinate: \(error)")
            return
        }

        process = p
        endDate = minutes > 0 ? Date().addingTimeInterval(TimeInterval(minutes * 60)) : nil
        isOn = true
    }

    func stop() {
        let p = process
        clear()
        p?.terminate()
    }

    private func clear() {
        process = nil
        endDate = nil
        isOn = false
    }

    /// "1:23:45" / "12:34" until `endDate`, or nil when off or running with no time limit.
    func timeLeft(at now: Date) -> String? {
        guard isOn, let endDate else { return nil }
        let s = max(0, Int(endDate.timeIntervalSince(now).rounded()))
        return s >= 3600
            ? String(format: "%d:%02d:%02d", s / 3600, s % 3600 / 60, s % 60)
            : String(format: "%d:%02d", s / 60, s % 60)
    }

    static func label(for minutes: Int) -> String {
        switch minutes {
        case 0: return "Until I turn it off"
        case ..<60: return "\(minutes) minutes"
        case 60: return "1 hour"
        default: return "\(minutes / 60) hours"
        }
    }
}

struct PanelView: View {
    @ObservedObject var caff: Caffeinator

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: Binding(
                get: { caff.isOn },
                set: { $0 ? caff.start() : caff.stop() }
            )) {
                Text("Keep Mac awake").font(.headline)
            }
            .toggleStyle(.switch)
            .frame(maxWidth: .infinity, alignment: .leading)

            // The countdown ticks only here, so the menu bar icon is never redrawn
            // except when the on/off state changes.
            TimelineView(.periodic(from: .now, by: 1)) { context in
                if let left = caff.timeLeft(at: context.date) {
                    Text("\(left) left")
                } else if caff.isOn {
                    Text("On until you turn it off")
                } else {
                    Text("Off")
                }
            }
            .font(.system(.title2, design: .rounded).monospacedDigit())
            .foregroundStyle(caff.isOn ? .primary : .secondary)

            Picker("For", selection: $caff.minutes) {
                ForEach(Caffeinator.durations, id: \.self) { m in
                    Text(Caffeinator.label(for: m)).tag(m)
                }
            }

            Divider()

            Button("Quit Caff") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        }
        .padding(14)
        .frame(width: 250)
    }
}

/// Menu bar icon: a mug, with steam rising from it when `steam` is true.
func cupImage(steam: Bool) -> NSImage {
    let img = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
        NSColor.black.set()

        // Body: flat top, rounded bottom.
        NSGraphicsContext.saveGraphicsState()
        NSRect(x: 0, y: 0, width: 18, height: 9.5).clip()
        NSBezierPath(roundedRect: NSRect(x: 2.5, y: 1.5, width: 10, height: 14), xRadius: 4, yRadius: 4).fill()
        NSGraphicsContext.restoreGraphicsState()

        // Handle.
        let handle = NSBezierPath()
        handle.appendArc(withCenter: NSPoint(x: 12.5, y: 6.3), radius: 2.2, startAngle: -90, endAngle: 90)
        handle.lineWidth = 1.4
        handle.stroke()

        if steam {
            for x in [5.0, 7.5, 10.0] {
                let wisp = NSBezierPath()
                wisp.move(to: NSPoint(x: x, y: 11.2))
                wisp.curve(to: NSPoint(x: x, y: 16.5),
                           controlPoint1: NSPoint(x: x + 1.8, y: 13),
                           controlPoint2: NSPoint(x: x - 1.8, y: 14.7))
                wisp.lineWidth = 1.1
                wisp.lineCapStyle = .round
                wisp.stroke()
            }
        }
        return true
    }
    img.isTemplate = true
    return img
}

@main
struct CaffApp: App {
    @StateObject private var caff = Caffeinator()

    init() {
        // A new menu bar item goes to the far left, which is the first place
        // macOS hides items when the bar is full (e.g. next to the notch).
        // Start further right instead; Cmd-dragging the icon overrides this.
        let key = "NSStatusItem Preferred Position Item-0"
        if UserDefaults.standard.object(forKey: key) == nil {
            UserDefaults.standard.set(260.0, forKey: key)
        }
    }

    var body: some Scene {
        MenuBarExtra {
            PanelView(caff: caff)
        } label: {
            Image(nsImage: cupImage(steam: caff.isOn))
        }
        .menuBarExtraStyle(.window)
    }
}
