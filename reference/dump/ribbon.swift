// ribbon.swift — draw an app's format bar (ribbon), rebuilt from the same AppKit
// controls the 10.9 app uses, in this Mac's Aqua and DarkAqua: the reference for
// what those controls should look like dark. Add a func per app as needed.
// Usage (modern Mac): swift ribbon.swift OUTPREFIX  ->  OUTPREFIX-light.png, OUTPREFIX-dark.png
// Read values from the PNGs raw: they are device RGB, as the 10.9 tests measure.
import AppKit
func popup(_ items: [String], _ w: CGFloat) -> NSView { let p = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: w, height: 22)); p.controlSize = .small; p.font = .systemFont(ofSize: 11); p.addItems(withTitles: items); return p }
func ribbon() -> NSView {
    let v = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 40))
    let size = NSComboBox(frame: NSRect(x: 0, y: 0, width: 50, height: 22)); size.controlSize = .small; size.font = .systemFont(ofSize: 11); size.stringValue = "12"
    let fg = NSColorWell(frame: NSRect(x: 0, y: 0, width: 32, height: 20)); fg.color = .black
    let bg = NSColorWell(frame: NSRect(x: 0, y: 0, width: 32, height: 20)); bg.color = .white
    let biu = NSSegmentedControl(labels: ["B", "I", "U"], trackingMode: .selectAny, target: nil, action: nil); biu.controlSize = .small
    let align = NSSegmentedControl(labels: ["L", "C", "R", "J"], trackingMode: .selectOne, target: nil, action: nil); align.controlSize = .small; align.selectedSegment = 0
    let views: [NSView] = [popup(["¶"], 40), popup(["Helvetica"], 110), popup(["Regular"], 80), size, fg, bg, biu, align, popup(["1.0"], 50), popup(["•"], 50)]
    var x: CGFloat = 8
    for c in views { (c as? NSControl)?.sizeToFit(); if c is NSColorWell { c.frame.size = NSSize(width: 32, height: 20) }; if c is NSComboBox { c.frame.size.width = 50 }
        c.frame.origin = NSPoint(x: x, y: (40 - c.frame.height) / 2); v.addSubview(c); x += c.frame.width + 8 }
    return v
}
func render(_ name: NSAppearance.Name, _ out: String) {
    let ap = NSAppearance(named: name)!
    let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 40), styleMask: [.titled], backing: .buffered, defer: false)
    w.appearance = ap
    let box = NSView(frame: w.contentView!.bounds); box.wantsLayer = true
    ap.performAsCurrentDrawingAppearance { box.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor }
    let r = ribbon(); box.addSubview(r); w.contentView = box
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1800, pixelsHigh: 80, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: 900, height: 40)
    ap.performAsCurrentDrawingAppearance { box.cacheDisplay(in: box.bounds, to: rep) }
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
}
_ = NSApplication.shared
render(.aqua, CommandLine.arguments[1] + "-light.png")
render(.darkAqua, CommandLine.arguments[1] + "-dark.png")
