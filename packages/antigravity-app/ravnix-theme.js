// Inject ravnix's stylesheet into the Antigravity App's own UI.
//
// ravnix's build of packages/antigravity-app puts this file and
// ravnix-theme.css (generated from ravnix.theme by
// modules/desktop/antigravity-app-theme.nix) in dist/ and loads this file as
// line 2 of dist/main.js. The App serves its UI from the language server on
// http://127.0.0.1:<port>; every window of that origin gets the stylesheet as
// a user stylesheet, once its document is ready.
//
// Nothing here may throw into the App: the App must start without its theme
// rather than not at all, so every step is caught and logged.
'use strict';

const fs = require('fs');
const path = require('path');

let css = null;

function readTheme() {
  if (css === null) {
    css = fs.readFileSync(path.join(__dirname, 'ravnix-theme.css'), 'utf8');
  }
  return css;
}

function themeContents(contents) {
  contents.on('dom-ready', () => {
    try {
      const url = new URL(contents.getURL());
      if (url.protocol !== 'http:' || url.hostname !== '127.0.0.1') {
        return;
      }
      Promise.resolve(contents.insertCSS(readTheme(), { cssOrigin: 'user' })).catch((error) => {
        console.error('[ravnix-theme] insertCSS failed:', error);
      });
    } catch (error) {
      console.error('[ravnix-theme] cannot theme window:', error);
    }
  });
}

try {
  const { app } = require('electron');
  app.on('web-contents-created', (_event, contents) => {
    try {
      themeContents(contents);
    } catch (error) {
      console.error('[ravnix-theme] cannot watch web contents:', error);
    }
  });
} catch (error) {
  console.error('[ravnix-theme] cannot install theme hook:', error);
}
