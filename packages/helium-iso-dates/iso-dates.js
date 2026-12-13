// Where a page formats a date and leaves the locale to the browser, use en-SE,
// which writes 2026-12-13 and 15:04. A locale that the page names keeps its
// format. README.md has the reasons and the known gaps.
//
// This runs in every page, before the page's scripts and among them, so:
//   - The functions are proxies of the originals. Name, length, "[native
//     code]" and the type and message of an error are the originals', with
//     nothing copied.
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

  // The locale the browser picks for `locales`, if it is an English one. No
  // other is replaced: en-SE would put English words into the dates of a German
  // browser.
  const english = (locales) => {
    try {
      const { locale } = new DateTimeFormat(locales).resolvedOptions();
      return /^en\b/.test(locale) ? locale : undefined;
    } catch {
      return undefined; // The user's list of languages can hold anything.
    }
  };
  const languages = navigator.languages;
  const byDefault = english();
  const byLanguages = english(languages);

  // The browser's own locale where the page leaves the choice to the browser,
  // or undefined: with no locale, an empty list, or navigator.languages itself,
  // the very object. A name never counts, not even navigator.language: a page
  // that names "en-GB" to split the date at "/" looks the same, and a wrong
  // date is worse than one in another order.
  const ownLocale = (locales) => {
    if (locales === languages) return byLanguages;
    try {
      return canonical(locales).length === 0 ? byDefault : undefined;
    } catch {
      return undefined; // The original throws the same, at its own time.
    }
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
