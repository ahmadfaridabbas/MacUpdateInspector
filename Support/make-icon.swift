// Draws the 1024×1024 app icon. Used by build-app.sh: swift Support/make-icon.swift out.png
import AppKit

let size: CGFloat = 1024
let output = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon-1024.png"

guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size),
                                 bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                 colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { exit(1) }

NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

// Rounded square with a teal gradient (macOS icon grid: 824pt body inside 1024 canvas).
let body = NSRect(x: 100, y: 100, width: 824, height: 824)
let shape = NSBezierPath(roundedRect: body, xRadius: 185, yRadius: 185)
NSGradient(colors: [NSColor(red: 0.05, green: 0.46, blue: 0.50, alpha: 1),
                    NSColor(red: 0.03, green: 0.20, blue: 0.27, alpha: 1)])!
    .draw(in: shape, angle: -90)

// Magnifying glass lens.
NSColor.white.setStroke()
let lens = NSBezierPath(ovalIn: NSRect(x: 290, y: 400, width: 360, height: 360))
lens.lineWidth = 56
lens.stroke()

// Handle.
let handle = NSBezierPath()
handle.move(to: NSPoint(x: 600, y: 440))
handle.line(to: NSPoint(x: 740, y: 300))
handle.lineWidth = 80
handle.lineCapStyle = .round
handle.stroke()

// Down arrow inside the lens (an update).
NSColor(red: 1.0, green: 0.78, blue: 0.30, alpha: 1).setFill()
let arrow = NSBezierPath()
arrow.move(to: NSPoint(x: 440, y: 680))
arrow.line(to: NSPoint(x: 500, y: 680))
arrow.line(to: NSPoint(x: 500, y: 560))
arrow.line(to: NSPoint(x: 555, y: 560))
arrow.line(to: NSPoint(x: 470, y: 470))
arrow.line(to: NSPoint(x: 385, y: 560))
arrow.line(to: NSPoint(x: 440, y: 560))
arrow.close()
arrow.fill()

NSGraphicsContext.restoreGraphicsState()

guard let png = rep.representation(using: .png, properties: [:]) else { exit(1) }
try png.write(to: URL(fileURLWithPath: output))
