// ravnix: ONLYOFFICE's dark document and its scrollbars in the theme
// (packages/onlyoffice). The package puts this at the top of each SDK file it
// patches, after a line that sets window.ravnixColors from the theme:
//
//   page      [r, g, b]  the dark page: Base
//   ink       [r, g, b]  what black becomes on it: Text
//   outline   [r, g, b]  a page's outline: Surface2
//   accent    [r, g, b]  the accent, which the dark mode leaves as it is
//   neutrals  [[r, g, b], ...]  the palette's greys, Crust to Text, each with
//             a red channel of its own
//
// It runs once per window; every SDK file of an editor carries it, so the one
// that loads first defines it.
(function () {
  if (window.ravnixShade) return;
  var c = window.ravnixColors;

  function rgb(a) {
    return "rgb(" + a[0] + "," + a[1] + "," + a[2] + ")";
  }

  // The SDK's object for a color, with its own (minified) keys in r, g, b
  // order, as the function it wraps returns them.
  function like(shape, a) {
    var k = Object.keys(shape), o = {};
    o[k[0]] = a[0];
    o[k[1]] = a[1];
    o[k[2]] = a[2];
    return o;
  }

  // The scroll code keeps a color as one grey level, the red channel of the
  // theme's value, and fades between levels. This gives the level back the
  // neutral it came from; a level between two snaps to the nearer, so a fade
  // is a step.
  window.ravnixShade = function (v) {
    var best = c.neutrals[0];
    for (var i = 1; i < c.neutrals.length; i++) {
      if (Math.abs(c.neutrals[i][0] - v) < Math.abs(best[0] - v)) best = c.neutrals[i];
    }
    return rgb(best);
  };

  // The dark mode's color of a document color. ONLYOFFICE keeps hue and
  // saturation and turns the lightness around (white to grey 58, black to
  // white). A neutral color (channels within 8 of each other) goes onto the
  // theme's ramp instead: white to the page, black to the ink. The accent
  // is a color of the dark theme already and stays (the spreadsheet's
  // active-cell frame, drawn through this, is the accent). The wrapped
  // function is also kept as ravnixDarkColor, for the style gallery.
  window.ravnixDarkContent = function (orig) {
    return (window.ravnixDarkColor = function (r, g, b) {
      var out = orig(r, g, b);
      if (r === c.accent[0] && g === c.accent[1] && b === c.accent[2]) return like(out, c.accent);
      if (Math.max(r, g, b) - Math.min(r, g, b) > 8) return out;
      var t = (r + g + b) / 765;
      return like(out, [0, 1, 2].map(function (i) {
        return Math.round(c.ink[i] + (c.page[i] - c.ink[i]) * t);
      }));
    });
  };

  // The PDF view draws no outline around a page; the package adds a call to
  // this next to its watermark's, with the same rectangle (turned: a page
  // rotated by 90 or 270 degrees). One device pixel, as the document
  // editor's page outline.
  window.ravnixPageOutline = function (ctx, x, y, w, h, turned) {
    if (turned) {
      x += (w - h) / 2;
      var s = w;
      w = h;
      h = s;
    }
    var px = Math.max(1, Math.round(window.devicePixelRatio || 1)), k = px / 2;
    ctx.save();
    ctx.lineWidth = px;
    ctx.strokeStyle = rgb(c.outline);
    ctx.strokeRect(x - k, y - k, w + px, h + px);
    ctx.restore();
  };

  // The document editor's style gallery draws each preview on white and
  // turns it into an image. On a dark document every pixel of it goes
  // through the dark color function (ravnixDarkColor, the SDK's, wrapped
  // above), as the page's colors do: white is the page, black the ink, a
  // hue keeps its hue, and the edges of the letters stay smooth. A preview
  // is drawn when the gallery is built, so the gallery is built again when
  // the document's mode changes (the editor's GenerateStyles, on its
  // "contenttheme:dark" event).
  var listening = false, cache = {};
  window.ravnixStyleImage = function (canvas) {
    var u = window.uitheme;
    if (!listening && window.Common && Common.NotificationCenter) {
      listening = true;
      Common.NotificationCenter.on("contenttheme:dark", function () {
        var api = window.Asc && Asc.editor;
        if (api && api.GenerateStyles) api.GenerateStyles();
      });
    }
    if (u && u.iscontentdark && u.type === "dark" && window.ravnixDarkColor) {
      var ctx = canvas.getContext("2d");
      var img = ctx.getImageData(0, 0, canvas.width, canvas.height), d = img.data;
      for (var i = 0; i < d.length; i += 4) {
        var key = (d[i] << 16) | (d[i + 1] << 8) | d[i + 2], to = cache[key];
        if (!to) {
          var o = window.ravnixDarkColor(d[i], d[i + 1], d[i + 2]), k = Object.keys(o);
          to = cache[key] = [o[k[0]], o[k[1]], o[k[2]]];
        }
        d[i] = to[0];
        d[i + 1] = to[1];
        d[i + 2] = to[2];
      }
      ctx.putImageData(img, 0, 0);
    }
    return canvas.toDataURL("image/png");
  };

  // Near-black (each channel below 10), which ONLYOFFICE turns into near-white
  // on the dark page: the ink.
  window.ravnixDarkInk = function (orig) {
    return function (r, g, b) {
      var out = orig(r, g, b);
      return r < 10 && g < 10 && b < 10 ? like(out, c.ink) : out;
    };
  };
})();
