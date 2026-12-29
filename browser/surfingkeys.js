const {
  aceVimMap,
  imap,
  iunmap,
  mapkey,
  imapkey,
  getClickableElements,
  vmapkey,
  map,
  unmap,
  vunmap,
  cmap,
  addSearchAlias,
  removeSearchAlias,
  tabOpenLink,
  readText,
  Clipboard,
  Front,
  Hints,
  Visual,
  RUNTIME,
} = api;

settings.scrollStepSize = 140;
settings.newTabPosition = "last";

// let ctrl+a select all in text fields (surfingkeys moves to the start of the line)
iunmap("<Ctrl-a>");

mapkey("p", "Open the clipboard's URL in the current tab", function () {
  Front.getContentFromClipboard(function (response) {
    window.location.href = response.data;
  });
});

// quit and save in embedded editor
aceVimMap("<Esc>", ":wq<CR>", "normal");

// open links from insert mode
api.imapkey('<Ctrl-y>', 'Open a link', function() {
    api.Hints.create("", api.Hints.dispatchMouseClick, {tabbed: true, active: true});
})


map("B", "b");
mapkey(
  "b",
  "Open a Bookmark in current tab",
  api.nativeCommand?.("searchBookmarks") ??
    (() => Front.openOmnibar({ type: "Bookmarks", tabbed: false }))
);

// open stuff in new tab
function getImageElements() {
  return Array.from(document.querySelectorAll("img"));
}

mapkey("zf", "Open an Image in a new tab", function () {
  Hints.create(getImageElements(), function (imageElement) {
    console.log(imageElement);
    var url = imageElement.getAttribute("src");
    window.open(url, "_blank");
  });
});

map("<Alt-t>", "<Alt-s>");

// history forward
map("L", "D");
// history back
map("z", "H");

// open links in new tab
map("e", "af");

map("F", "C");
map("O", "t");
map("ö", "gx$");
map("u", "e");

map("P", "cc");
map("gi", "i");
map("gf", "w");
map("H", "S");
map("u", "U");
map("L", "D");
map("gt", "R");
map("gT", "E");
map("yf", "ya");
map("`", "'");
// swap two keys. map() copies the action of the old key at the time it runs, so
// a plain map(a, b) then map(b, a) gives both keys the same action; go through a spare key
function swapKeys(a, b) {
  const spare = "<Ctrl-Alt-x>";
  map(spare, a);
  map(a, b);
  map(b, spare);
  unmap(spare);
}
swapKeys("sf", "ss");
swapKeys(";sf", ";ss");

// scroll like in vim. Builds of Firefox with nativeCommand also scroll where the
// add-on can't (about: pages, PDFs), those with dmap also in DevTools, by the same
// distances as in config/nvim/lua/scroll.lua
[
  ["<Ctrl-e>", "Scroll down", "scrollDown", "down", "3<Ctrl-e>3j"],
  ["<Ctrl-y>", "Scroll up", "scrollUp", "up", "3<Ctrl-y>3k"],
  ["<Ctrl-d>", "Scroll half page down", "scrollHalfPageDown", "pageDown", "18j"],
  ["<Ctrl-u>", "Scroll half page up", "scrollHalfPageUp", "pageUp", "18k"],
].forEach(([key, annotation, command, direction, devtoolsKeys]) => {
  mapkey(
    key,
    `#2${annotation}`,
    api.nativeCommand?.(command) ?? (() => api.Normal.scroll(direction))
  );
  api.dmap?.(key, devtoolsKeys);
});

unmap(".");
unmap("gr");
unmap("sg");
unmap("sd");
unmap("sb");
unmap("ga");
unmap("sw");
unmap("S");
unmap(";dh");
//unmap("t");
unmap("cpToggle");
unmap(";cpCopy");
unmap(";apApply");
unmap("spaset");
unmap("spbset");
unmap("spdset");
unmap("spsset");
unmap("spcset");
unmap("spishow");
unmap("sfrshow");

// website specific bindings
unmap("j", /youtube.com/);
unmap("k", /youtube.com/);
unmap("l", /youtube.com/);

mapkey(
    'h',
    'Fullscreen current video',
    function() {
        document.querySelector('.ytp-fullscreen-button')?.click();
    },
    { domain: /:\/\/www\.youtube\.com/ }
);



settings.theme = `
/*.sk_theme {
    background: rgba(0, 50, 70, 0.95);
}

.sk_theme input {
    color: white;
}

.sk_theme#sk_omnibar {
    box-shadow: 0 0 15px 0px rgba(255, 255, 255, 0.9);
}

.sk_theme #sk_omnibarSearchResult > ul {
}
*/

.sk_theme #sk_omnibarSearchResult > ul > li {
    margin: 5px 10px;
    background-color: rgba(255, 255, 255, 1);
    font-size: 16px;
    transition: 0.3s all;
    border-radius: 5px;
}
/*

.sk_theme #sk_omnibarSearchResult > ul > li:hover, .sk_theme #sk_omnibarSearchResult > ul > .focused {
    cursor: pointer;
    font-size: 20px;
    background-color: rgba(205, 222, 249, 0.9) !important;
}

*/
`;
