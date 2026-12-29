# The layout editor and the session do not lay out at the same scale on an iPad

`TouchLayoutEditorCanvas` and `TouchOverlayView` both ask `TouchOverlayLayout`
for their frames, so "the editor shows what the session will draw" reads as
exact. It is exact on a phone. On an iPad it is off by a few percent, for
every control, moved or not.

The layout's scale comes from the window less its safe area
(`min(short / 402, long / 874)`), and upright the long side is the tighter
ratio on both devices. On a 13" iPad upright, FIRE at its largest size (160
reference points) measured 240.9 pt in the editor and 246.7 pt in play: scales
of 1.505 and 1.542, which is a long side 32 pt longer in the session. That is
the height of the iPad's status bar, which the editor's full-screen cover
keeps and the session hides. (The 32 pt is inferred from the two widths; the
insets themselves were not read.) On an iPhone 18 Pro the two agreed to
within a point: its top inset is the sensor housing's and stays whether or
not the status bar is shown.

What it cost: the first version of
`TouchLayoutEditorTests.testResizedButtonsSurviveRelaunchAndAreHitAtTheirNewSize`
(issue #647) compared the in-game width with the editor's to within a point.
It passed on the phone and failed on the iPad, and the failure read as
"the size was not kept". The positions test beside it had never noticed,
because it allows 24 pt.

What to do: when a UI test compares a size between the editor and a session,
measure the difference on a control nobody touched (the test uses
`weaponNextButton`) and expect the others to differ by exactly that. Do not
widen the tolerance instead: a tolerance wide enough for 2.4% of 240 pt hides
a slider that is a few points off.

The same few percent, rounded, is not a few percent. The size of the art's
pixel was first `round(2 × scale)`; on an upright iPad mini that rounded 1.237
to 2 in the editor and 1.273 to 3 in play, and every icon was half as big
again in play (review of pull request #722). A value that steps must come from
the window's bounds, which the two share, and not from the scale:
`TouchOverlayLayout.pixelSize` does.

Look for every step, not only the one that was reported. The icon itself comes
in sizes, each twice the one before, and was still chosen by the drawn
diameter: FIRE set to 139-143 on an upright iPad mini had a 60 pt icon in the
editor and a 120 pt one in play. That choice has to follow the control's size
and not only the window's, so it uses the scale with the status bar's inset
left out (`TouchOverlayLayout.iconDiameter(for:)`), which the two also share.
`PixelControlArtTests` holds both to every iPad size, with and without the
status bar, and sweeps the size slider.

Not fixed here: making the two scales equal means the editor hiding the
status bar or the layout ignoring the top inset for its scale, and either one
moves every default on the iPad.

**Provenance:** issue #647, 2026-12-09, measured on the iPad Pro 13-inch (M4)
simulator, iOS 27.0.
