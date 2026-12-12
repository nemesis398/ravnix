// Where a page formats a date in the browser's own locale, use en-SE, which
// writes 2026-12-13 and 15:04. README.md has the reasons and the known gaps.
//
// This runs in every page, before the page's scripts and among them, so:
//   - The functions are proxies of the originals. Name, length, errors and
//     "[native code]" are the originals', with nothing copied.
//   - What it calls later is taken now: a page may replace Reflect.apply or
//     WeakMap.prototype.get. The handlers have no prototype, or a page's
//     Object.prototype.get would become a trap.
//   - Anything unexpected goes to the original function as it came.
(() => {
  "use strict";
  const ISO = "en-SE";
  const { apply, construct, defineProperty } = Reflect;
  const canonical = Intl.getCanonicalLocales;
  const DateTimeFormat = Intl.DateTimeFormat;
  const proto = DateTimeFormat.prototype;

  // The locales that are the browser's own. Only English ones are replaced:
  // en-SE would put English words into the dates of a German browser.
  const english = (locale) => (/^en\b/.test(locale) ? locale : undefined);
  const byDefault = english(new DateTimeFormat().resolvedOptions().locale);
  const preferred = english(navigator.language);

  // The own locale that `locales` asks for, or undefined for another one. The
  // first locale decides, as in the browser, which has every English one.
  const ownLocale = (locales) => {
    let first;
    try {
      const list = canonical(locales);
      if (list.length === 0) return byDefault;
      first = list[0];
    } catch {
      return undefined; // The original throws the same, at its own time.
    }
    return first === byDefault || first === preferred ? first : undefined;
  };

  // The formats made in en-SE, with the own locale each stands for. The
  // methods are own properties, out of the page's reach.
  const standsFor = new WeakMap();
  standsFor.get = WeakMap.prototype.get;
  standsFor.set = WeakMap.prototype.set;

  const replace = (object, name, handler) => {
    const value = new Proxy(object[name], { __proto__: null, ...handler });
    defineProperty(object, name, { value }); // The flags stay.
    return value;
  };

  const make = (args, original) => {
    const own = ownLocale(args[0]);
    if (own === undefined) return original(args);
    const format = original([ISO, args[1]]);
    standsFor.set(format, own);
    return format;
  };
  const replacement = replace(Intl, "DateTimeFormat", {
    construct: (target, args, newTarget) => make(args, (a) => construct(target, a, newTarget)),
    apply: (target, self, args) => make(args, (a) => apply(target, self, a)),
  });
  defineProperty(proto, "constructor", { value: replacement });

  // A format still reports the own locale. Pages hand it on to the number
  // formats, and en-SE writes 1 234,5.
  replace(proto, "resolvedOptions", {
    apply: (target, self, args) => {
      const options = apply(target, self, args);
      const own = standsFor.get(self);
      if (own !== undefined) options.locale = own;
      return options;
    },
  });

  const toLocale = {
    apply: (target, self, args) =>
      apply(target, self, ownLocale(args[0]) === undefined ? args : [ISO, args[1]]),
  };
  replace(Date.prototype, "toLocaleString", toLocale);
  replace(Date.prototype, "toLocaleDateString", toLocale);
  replace(Date.prototype, "toLocaleTimeString", toLocale);
  if (typeof Temporal === "object") {
    for (const name of ["Instant", "PlainDate", "PlainDateTime", "PlainMonthDay", "PlainTime", "PlainYearMonth", "ZonedDateTime"]) {
      replace(Temporal[name].prototype, "toLocaleString", toLocale);
    }
  }
})();
