"use strict";
// Window regions are in DIP, like Electron bounds and renderer CSS pixels.
function appendRoundedRows(rows, rect, bounds) {
  if (
    !rect ||
    !["x", "y", "width", "height", "topRadius", "bottomRadius"].every((k) =>
      Number.isFinite(rect[k]),
    )
  )
    return false;
  const x = Math.max(0, Math.round(rect.x)),
    y = Math.max(0, Math.round(rect.y));
  const width = Math.min(Math.round(rect.width), bounds.width - x),
    height = Math.min(Math.round(rect.height), bounds.height - y);
  if (width < 1 || height < 1 || height > 4096) return false;
  const top = Math.max(0, Math.min(rect.topRadius, width / 2, height / 2)),
    bottom = Math.max(0, Math.min(rect.bottomRadius, width / 2, height / 2));
  for (let i = 0; i < height; i++) {
    const r = i < top ? top : i >= height - bottom ? bottom : 0;
    const dy =
      i < top
        ? top - i - 0.5
        : i >= height - bottom
          ? i + 0.5 - (height - bottom)
          : 0;
    const inset = r
      ? Math.ceil(r - Math.sqrt(Math.max(0, r * r - dy * dy)))
      : 0;
    if (width - 2 * inset > 0)
      rows.push({
        x: x + inset,
        y: y + i,
        width: width - 2 * inset,
        height: 1,
      });
  }
  return true;
}
function roundedRegion(input, bounds) {
  const rows = [];
  if (!appendRoundedRows(rows, input, bounds))
    throw Error("Invalid window region");
  if (Array.isArray(input.extra)) {
    for (const extra of input.extra.slice(0, 8)) {
      appendRoundedRows(rows, extra, bounds);
    }
  }
  return rows;
}
function materialFor({
  platform,
  release,
  enabled,
  transparency = true,
  highContrast = false,
  regionReady = false,
  settings = false,
}) {
  return platform === "win32" &&
    Number(String(release).split(".")[2]) >= 22621 &&
    enabled &&
    transparency &&
    !highContrast &&
    (settings || regionReady)
    ? settings
      ? "mica"
      : "acrylic"
    : "none";
}
module.exports = { roundedRegion, materialFor };
