// Draws the app icon: a dark tile with a notch hanging from its top edge and one status dot.
ObjC.import("AppKit")

function run(argv) {
  const rep = $.NSBitmapImageRep.alloc.initWithBitmapDataPlanesPixelsWidePixelsHighBitsPerSampleSamplesPerPixelHasAlphaIsPlanarColorSpaceNameBytesPerRowBitsPerPixel(
    null, 1024, 1024, 8, 4, true, false, $.NSDeviceRGBColorSpace, 0, 0)
  $.NSGraphicsContext.setCurrentContext($.NSGraphicsContext.graphicsContextWithBitmapImageRep(rep))
  const color = (r, g, b) => $.NSColor.colorWithSRGBRedGreenBlueAlpha(r, g, b, 1)
  const round = (x, y, w, h, r) =>
    $.NSBezierPath.bezierPathWithRoundedRectXRadiusYRadius($.NSMakeRect(x, y, w, h), r, r)

  const tile = round(100, 100, 824, 824, 185)
  $.NSGradient.alloc.initWithStartingColorEndingColor(color(0.36, 0.40, 0.48), color(0.17, 0.19, 0.24))
    .drawInBezierPathAngle(tile, -90)
  tile.addClip
  color(0, 0, 0).setFill
  round(262, 640, 500, 400, 90).fill
  color(0.30, 0.85, 0.45).setFill
  $.NSBezierPath.bezierPathWithOvalInRect($.NSMakeRect(472, 708, 80, 80)).fill

  rep.representationUsingTypeProperties($.NSBitmapImageFileTypePNG, $.NSDictionary.dictionary)
    .writeToFileAtomically(argv[0], true)
}
