// Draws the app icon: a phone outline on a dark rounded square. Usage: swift icon.swift out.png
import AppKit
let s: CGFloat = 1024
let img = NSImage(size: NSSize(width: s, height: s))
img.lockFocus()
NSColor(calibratedRed: 0.10, green: 0.11, blue: 0.16, alpha: 1).setFill()
NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185).fill()
let phone = NSBezierPath(roundedRect: NSRect(x: 362, y: 210, width: 300, height: 604), xRadius: 64, yRadius: 64)
phone.lineWidth = 30
NSColor(calibratedRed: 0.55, green: 0.78, blue: 1.0, alpha: 1).setStroke(); phone.stroke()
NSColor(calibratedRed: 0.55, green: 0.78, blue: 1.0, alpha: 1).setFill()
NSBezierPath(roundedRect: NSRect(x: 462, y: 752, width: 100, height: 26), xRadius: 13, yRadius: 13).fill()
// "mirror" arcs either side
for (x, dir) in [(300.0, -1.0), (724.0, 1.0)] {
    let arc = NSBezierPath(); arc.lineWidth = 26; arc.lineCapStyle = .round
    arc.appendArc(withCenter: NSPoint(x: x - 80 * dir, y: 512), radius: 110,
                  startAngle: dir > 0 ? -40 : 140, endAngle: dir > 0 ? 40 : 220)
    arc.stroke()
}
img.unlockFocus()
let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
