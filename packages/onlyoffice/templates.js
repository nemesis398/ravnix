// The user's own templates on ONLYOFFICE's start page, below "Create new".
//
// ONLYOFFICE 10.0.0 lists only the templates of its web server. The program
// still collects the files of
// ~/.local/share/onlyoffice/desktopeditors/templates, draws a preview of each
// and opens one as a new document; what is gone is the page that shows them.
// This script, put at the end of index.html by ./default.nix, is that page's
// part: it asks once and adds a row. Without files there is no row.
//
// The program answers through window.onaddtemplates, first with the names and
// a second time with the previews. This script asks once per start, so a new
// file shows after a restart of ONLYOFFICE. The page's own code sets a function of that
// name too, when it starts, after this script. So the script waits until
// "Create new" stands, and then takes the place of that function and calls it.
(() => {
  const editor = window.AscDesktopEditor;
  if (!editor || !editor.LocalFileTemplates || !editor.openTemplate) return;
  const lang = new URLSearchParams(location.search).get("lang") || "en";
  const heading = lang.startsWith("de") ? "Meine Vorlagen" : "My templates";
  let templates = [];
  let asked = false;

  // The program writes the three values of a file as XML, with & as &amp; and
  // ' as &apos;, and takes a path back as it is on the disk.
  const entities = { amp: "&", apos: "'", quot: '"', lt: "<", gt: ">" };
  const plain = (text) => (text || "").replace(/&(amp|apos|quot|lt|gt);/g, (_, e) => entities[e]);

  const tile = ({ path, name, icon }) => {
    const label = name.replace(/\.[^.]+$/, "");
    const button = document.createElement("button");
    button.type = "button";
    button.title = label;
    button.addEventListener("click", () => editor.openTemplate(path, label));
    const preview = document.createElement("span");
    preview.className = "ravnix-template-preview";
    if (icon) {
      const image = document.createElement("img");
      image.alt = "";
      // Encoded by component, because a name can hold a # or a ?.
      image.src = "onlyoffice://plugin/" + icon.split("/").map(encodeURIComponent).join("/");
      preview.append(image);
    }
    const text = document.createElement("span");
    text.className = "ravnix-template-name";
    text.textContent = label;
    button.append(preview, text);
    return button;
  };

  // The page is built anew each time it is opened, so the row is put back
  // whenever it is missing.
  const show = (changed) => {
    const create = document.querySelector(".home-page > .new-doc-section");
    if (!create) return;
    if (!asked) {
      asked = true;
      const theirs = window.onaddtemplates;
      window.onaddtemplates = (list, ...rest) => {
        if (theirs) theirs(list, ...rest);
        receive(list);
      };
      editor.LocalFileTemplates(lang);
    }
    const old = create.parentElement.querySelector(":scope > .ravnix-templates");
    if (old && !changed) return;
    if (old) old.remove();
    if (!templates.length) return;
    const section = document.createElement("section");
    section.className = "ravnix-templates";
    const title = document.createElement("h2");
    title.textContent = heading;
    const grid = document.createElement("div");
    grid.append(...templates.map(tile));
    section.append(title, grid);
    create.after(section);
  };

  const receive = (list) => {
    templates = (Array.isArray(list) ? list : [])
      .filter((t) => t && t.path && t.name)
      .map((t) => ({ path: plain(t.path), name: plain(t.name), icon: plain(t.icon) }))
      .filter(
        // Office files and PDF forms, but not the lock file of a document that
        // is open, nor a hidden one. The program also lists text files.
        (t) =>
          !/^(\.|~\$)/.test(t.name) &&
          /\.(do[ct][xm]?|od[tsp]|ot[tsp]|xl[st][xm]?|p[po]t[xm]?|pdf)$/i.test(t.name),
      );
    templates.sort((a, b) => a.name.localeCompare(b.name));
    show(true);
  };
  new MutationObserver(() => show(false)).observe(document.body, { childList: true, subtree: true });
  show(false);
})();
