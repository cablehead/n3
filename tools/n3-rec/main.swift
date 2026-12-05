// n3-rec records the whole main display to <dir>/screen.mp4 and every key,
// pointer move, click and scroll to <dir>/events.jsonl, until it gets SIGINT
// or SIGTERM. Run it as an app (open -n N3Rec.app --args <dir>) so macOS asks
// for Screen Recording and Input Monitoring for it, not for its caller.
//
// events.jsonl: the first line is the take itself,
//   {"take": {"started": <epoch ms>, "display": {"w", "h", "scale"}}}
// then one line per event, t in ms from the first frame:
//   {"t", "type": "key", "down", "key", "code", "mods"}
//   {"t", "type": "move" | "down" | "up" | "drag" | "scroll", "x", "y", "button"?, "dx"?, "dy"?}
// x and y are points from the display's top left.
import AppKit
import CoreGraphics
import Foundation
import ScreenCaptureKit

setvbuf(stdout, nil, _IOLBF, 0)
func fail(_ s: String) -> Never { FileHandle.standardError.write((s + "\n").data(using: .utf8)!); exit(1) }

let args = CommandLine.arguments
guard args.count > 1 else { fail("usage: n3-rec <dir>") }
let dir = URL(fileURLWithPath: args[1], isDirectory: true)
try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
FileManager.default.createFile(atPath: dir.appendingPathComponent("events.jsonl").path, contents: nil)
let log = try! FileHandle(forWritingTo: dir.appendingPathComponent("events.jsonl"))
try? "\(getpid())".write(to: dir.appendingPathComponent("pid"), atomically: true, encoding: .utf8)

var t0: TimeInterval? = nil  // uptime of the first frame
var pending: [[String: Any]] = []  // events before the first frame, timed once it comes
func write(_ o: [String: Any]) {
  if let d = try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys]) { log.write(d); log.write("\n".data(using: .utf8)!) }
}
func emit(_ o: [String: Any], at up: TimeInterval) {
  var o = o
  if let t0 { o["t"] = Int(((up - t0) * 1000).rounded()); write(o) } else { o["up"] = up; pending.append(o) }
}

// keys and the pointer: a listen-only tap sees them in every app
func mods(_ f: CGEventFlags) -> [String] {
  var m: [String] = []
  if f.contains(.maskControl) { m.append("ctrl") }
  if f.contains(.maskAlternate) { m.append("alt") }
  if f.contains(.maskShift) { m.append("shift") }
  if f.contains(.maskCommand) { m.append("meta") }
  return m
}
let types: [CGEventType] = [.keyDown, .keyUp, .flagsChanged, .mouseMoved, .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
                            .otherMouseDown, .otherMouseUp, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .scrollWheel]
let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
let tap: CGEventTapCallBack = { _, type, ev, _ in
  let up = ProcessInfo.processInfo.systemUptime
  switch type {
  case .tapDisabledByTimeout, .tapDisabledByUserInput:
    if let t = tapPort { CGEvent.tapEnable(tap: t, enable: true) }
  case .keyDown, .keyUp:
    let ns = NSEvent(cgEvent: ev)
    var o: [String: Any] = ["type": "key", "down": type == .keyDown, "code": ev.getIntegerValueField(.keyboardEventKeycode),
                            "key": ns?.charactersIgnoringModifiers ?? "", "mods": mods(ev.flags)]
    if ev.getIntegerValueField(.keyboardEventAutorepeat) != 0 { o["repeat"] = true }
    emit(o, at: up)
  case .flagsChanged:
    emit(["type": "mods", "code": ev.getIntegerValueField(.keyboardEventKeycode), "mods": mods(ev.flags)], at: up)
  case .scrollWheel:
    let p = ev.location
    emit(["type": "scroll", "x": p.x, "y": p.y, "dx": ev.getDoubleValueField(.scrollWheelEventPointDeltaAxis2),
          "dy": ev.getDoubleValueField(.scrollWheelEventPointDeltaAxis1)], at: up)
  default:
    let p = ev.location
    let kind: String
    switch type {
    case .mouseMoved: kind = "move"
    case .leftMouseDown, .rightMouseDown, .otherMouseDown: kind = "down"
    case .leftMouseUp, .rightMouseUp, .otherMouseUp: kind = "up"
    default: kind = "drag"
    }
    var o: [String: Any] = ["type": kind, "x": p.x, "y": p.y]
    if kind != "move" { o["button"] = ev.getIntegerValueField(.mouseEventButtonNumber) }
    emit(o, at: up)
  }
  return Unmanaged.passUnretained(ev)
}
var tapPort: CFMachPort? = nil
if !CGPreflightListenEventAccess() { CGRequestListenEventAccess() }
tapPort = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly, eventsOfInterest: mask, callback: tap, userInfo: nil)
guard let tapPort else { fail("no Input Monitoring permission: keys and the pointer can't be logged") }
CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tapPort, 0), .commonModes)
CGEvent.tapEnable(tap: tapPort, enable: true)

// the screen: the main display, at its full pixel size, up to 60 frames a second
final class Rec: NSObject, SCRecordingOutputDelegate, SCStreamDelegate {
  var stream: SCStream?
  func recordingOutputDidStartRecording(_ r: SCRecordingOutput) {
    DispatchQueue.main.async {
      let up = ProcessInfo.processInfo.systemUptime
      t0 = up
      for var o in pending { let at = o.removeValue(forKey: "up") as! TimeInterval; o["t"] = Int(((at - up) * 1000).rounded()); write(o) }
      pending = []
      print("recording")
    }
  }
  func recordingOutput(_ r: SCRecordingOutput, didFailWithError e: Error) { fail("recording failed: \(e)") }
  func recordingOutputDidFinishRecording(_ r: SCRecordingOutput) { DispatchQueue.main.async { try? log.close(); print("saved"); exit(0) } }
  func stream(_ s: SCStream, didStopWithError e: Error) { fail("capture stopped: \(e)") }
}
let rec = Rec()
Task {
  do {
    let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
    guard let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) ?? content.displays.first else { fail("no display") }
    let mode = CGDisplayCopyDisplayMode(display.displayID)
    let px = mode?.pixelWidth ?? display.width
    let scale = Double(px) / Double(display.width)
    let cfg = SCStreamConfiguration()
    cfg.width = px
    cfg.height = Int(Double(display.height) * scale)
    cfg.minimumFrameInterval = CMTime(value: 1, timescale: 60)
    cfg.showsCursor = true
    cfg.queueDepth = 8
    let stream = SCStream(filter: SCContentFilter(display: display, excludingWindows: []), configuration: cfg, delegate: rec)
    let out = SCRecordingOutputConfiguration()
    out.outputURL = dir.appendingPathComponent("screen.mp4")
    out.outputFileType = .mp4
    // HEVC: H.264 at a Retina screen's full size (4112 wide) is past what
    // Safari draws, a blank player (n3 #1637); HEVC at full size plays
    out.videoCodecType = .hevc
    try stream.addRecordingOutput(SCRecordingOutput(configuration: out, delegate: rec))
    write(["take": ["started": Int(Date().timeIntervalSince1970 * 1000), "display": ["w": display.width, "h": display.height, "scale": scale]]])
    try await stream.startCapture()
    rec.stream = stream
  } catch { fail("can't record the screen: \(error.localizedDescription)") }
}

// SIGINT or SIGTERM stops the take; the file is complete once "saved" prints
var sources: [DispatchSourceSignal] = []
for s in [SIGINT, SIGTERM] {
  signal(s, SIG_IGN)
  let src = DispatchSource.makeSignalSource(signal: s, queue: .main)
  src.setEventHandler { Task { try? await rec.stream?.stopCapture() } }
  src.resume()
  sources.append(src)
}
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
app.run()
