const languages = {
  shell: {
    label: "Shell",
    copyLabel: "Copy shell commands",
    tokens: /(?<command>^[a-z][\w-]*)|(?<value>https?:\/\/[^\s]+)|(?<option>--?[\w-]+)|(?<operator>[>\\])/gm,
  },
  toml: {
    label: "TOML",
    copyLabel: "Copy TOML",
    tokens: /(?<option>^[\w-]+)|(?<value>"[^"\n]*"|\b\d+\b)|(?<operator>=)/gm,
  },
};

function highlight(code, source, tokens) {
  const fragment = document.createDocumentFragment();
  let offset = 0;
  for (const match of source.matchAll(tokens)) {
    fragment.append(source.slice(offset, match.index));
    const token = document.createElement("span");
    const kind = Object.keys(match.groups).find((key) => match.groups[key] !== undefined);
    token.className = "token-" + kind;
    token.textContent = match[0];
    fragment.append(token);
    offset = match.index + match[0].length;
  }
  fragment.append(source.slice(offset));
  code.replaceChildren(fragment);
}

for (const code of document.querySelectorAll("pre > code[data-language]")) {
  const language = languages[code.dataset.language];
  const source = code.textContent;
  const pre = code.parentElement;
  const snippet = document.createElement("div");
  const toolbar = document.createElement("div");
  const label = document.createElement("span");
  const button = document.createElement("button");
  const status = document.createElement("span");

  snippet.className = "snippet";
  toolbar.className = "snippet-toolbar";
  label.textContent = language.label;
  button.type = "button";
  button.textContent = "Copy";
  button.setAttribute("aria-label", language.copyLabel);
  status.setAttribute("role", "status");
  toolbar.append(label, status, button);
  pre.before(snippet);
  snippet.append(toolbar, pre);
  highlight(code, source, language.tokens);

  button.addEventListener("click", async () => {
    status.textContent = "";
    try {
      await navigator.clipboard.writeText(source);
      status.textContent = "Copied";
    } catch {
      const range = document.createRange();
      range.selectNodeContents(code);
      window.getSelection().removeAllRanges();
      window.getSelection().addRange(range);
      status.textContent = "Selected. Press Ctrl+C or Command+C.";
    }
  });
}
