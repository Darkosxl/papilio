// Building the page. Text from articles only ever becomes text nodes: nothing here parses HTML.
export function h(tag, attrs = {}, ...kids) {
  const el = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs || {})) {
    if (v === null || v === undefined || v === false) continue;
    if (k.startsWith('on')) el.addEventListener(k.slice(2), v);
    else el.setAttribute(k, v === true ? '' : v);
  }
  for (const kid of kids.flat(Infinity)) if (kid !== null && kid !== undefined && kid !== false) el.append(kid);
  return el;
}

export const webUrl = s => { try { const u = new URL(s); return u.protocol === 'http:' || u.protocol === 'https:' ? u.href : null; } catch { return null; } };

export const external = (href, attrs, ...kids) =>
  webUrl(href) ? h('a', { ...attrs, href: webUrl(href), target: '_blank', rel: 'noopener noreferrer' }, kids) : h('span', attrs, kids);

/* SVG and MathML made by a library arrive as a string or an element with style attributes, which the
   page's policy refuses; setting the same style through the object model is allowed. */
function adopt(el) {
  const styled = [...el.querySelectorAll('[style]'), ...(el.hasAttribute('style') ? [el] : [])].map(n => [n, n.getAttribute('style')]);
  for (const [n] of styled) n.removeAttribute('style');
  const out = document.importNode(el, true);
  const copies = [...out.querySelectorAll('*'), out];
  const originals = [...el.querySelectorAll('*'), el];
  for (const [n, css] of styled) copies[originals.indexOf(n)].style.cssText = css;
  return out;
}

export function svg(markup) {
  return adopt(new DOMParser().parseFromString(markup.replace('<svg ', '<svg xmlns="http://www.w3.org/2000/svg" '), 'image/svg+xml').documentElement);
}

export const butterfly = (wing, open) => svg(window.Papilio.wing.svg(wing, { open, px: 48 }));
export const flower = (wing, px) => svg(window.Papilio.wing.flower(wing, { px }));

export function formula(tex, alt, display) {
  const box = document.createElement('span');
  try {
    window.temml.render(tex, box, { displayMode: display, throwOnError: true, trust: false });
  } catch {
    box.textContent = alt || tex;
    return box;
  }
  return adopt(box);
}
