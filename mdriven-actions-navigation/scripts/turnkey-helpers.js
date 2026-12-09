// Helpers loaded into each page by turnkey-check.ps1 as window.tk.
// Every helper is synchronous and returns a short string, so one -Steps entry
// such as "tk.card('ORD-016')" prints a compact result instead of a screenshot.
(function () {
  var ICONS = '.mi,.material-icons,.material-icons-outlined,.material-symbols-outlined,md-icon,mat-icon,i';
  function visible(e) { return !!(e && e.offsetParent !== null); }
  // label without icon names (a button "check_circle Mark paid" -> "Mark paid")
  function label(e) {
    var t = e.querySelector('.tk-button__text');
    if (t && t.textContent.trim()) return t.textContent.replace(/\s+/g, ' ').trim();
    var c = e.cloneNode(true);
    c.querySelectorAll(ICONS).forEach(function (i) { i.remove(); });
    return (c.innerText || c.textContent || e.value || e.title || e.getAttribute('aria-label') || '').replace(/\s+/g, ' ').trim();
  }
  function clickables(root) {
    return [].slice.call((root || document).querySelectorAll('button,a,[role=button],input[type=button],input[type=submit]')).filter(visible);
  }
  function same(a, b) { return a.toLowerCase() === b.toLowerCase(); }
  function findButton(text, root) {
    var all = clickables(root).filter(function (b) { return label(b); });
    return all.find(function (b) { return same(label(b), text); }) ||
      all.find(function (b) { return label(b).toLowerCase().indexOf(text.toLowerCase()) >= 0; });
  }
  // smallest visible element whose text contains the given text
  function findText(text, root) {
    var hits = [].slice.call((root || document.body).querySelectorAll('*')).filter(function (e) {
      return visible(e) && (e.innerText || '').indexOf(text) >= 0;
    });
    return hits.filter(function (e) { return !hits.some(function (h) { return h !== e && e.contains(h); }); })[0];
  }
  // the card/row around a text: climb until the ancestor also holds a button
  function cardOf(text, root) {
    var e = findText(text, root);
    while (e && e !== document.body && !clickables(e).length) e = e.parentElement;
    return e && e !== document.body ? e : null;
  }
  function short(s, n) { s = (s || '').replace(/\s+/g, ' ').trim(); return s.length > n ? s.slice(0, n) + '...' : s; }
  function names(list) { return list.map(function (b) { var l = label(b); return l && (b.disabled ? l + ' (disabled)' : l); }).filter(Boolean).join(' | '); }
  function setValue(el, v) {
    var proto = el.tagName === 'TEXTAREA' ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
    Object.getOwnPropertyDescriptor(proto, 'value').set.call(el, v);
    el.dispatchEvent(new Event('input', { bubbles: true }));
    el.dispatchEvent(new Event('change', { bubbles: true }));
    el.dispatchEvent(new Event('blur', { bubbles: true }));
  }
  function dialogEl() {
    return [].slice.call(document.querySelectorAll('[role=dialog],.tk-modal,md-dialog')).filter(visible).pop();
  }

  window.tk = {
    // visible buttons and links, optionally inside the card around a text
    buttons: function (near) {
      var root = near ? cardOf(near) : null;
      if (near && !root) return 'no card with "' + near + '"';
      return names(clickables(root)) || '(none)';
    },
    // click a visible button or link by label (exact first, then contains), optionally inside a card
    click: function (text, near) {
      var root = near ? cardOf(near) : null;
      if (near && !root) return 'no card with "' + near + '"';
      var b = findButton(text, root);
      if (!b) return 'no button "' + text + '"' + (near ? ' in "' + near + '"' : '') + '; have: ' + names(clickables(root));
      b.click();
      return 'clicked "' + label(b) + '"';
    },
    // text and buttons of the card or row around a text, e.g. tk.card('ORD-016')
    card: function (near, n) {
      var c = cardOf(near);
      if (!c) return findText(near) ? 'found "' + near + '" but no buttons around it' : 'no "' + near + '" on page';
      return short(c.innerText, n || 300) + ' || buttons: ' + (names(clickables(c)) || '(none)');
    },
    // is a text on the page (true/false), or how often it occurs
    has: function (text) { return (document.body.innerText.split(text).length - 1) + 'x "' + text + '"'; },
    // page text, shortened
    text: function (n, sel) { var r = sel ? document.querySelector(sel) : document.body; return r ? short(r.innerText, n || 800) : 'no ' + sel; },
    // set an input by its label, placeholder, aria-label or name
    fill: function (field, value) {
      var f = field.toLowerCase();
      var inputs = [].slice.call(document.querySelectorAll('input,textarea')).filter(function (i) { return visible(i) && i.type !== 'hidden'; });
      var el = inputs.find(function (i) {
        var lab = i.id && document.querySelector('label[for="' + i.id + '"]');
        var wrap = i.closest('label,.tk-field,md-input-container,.form-group');
        return [i.placeholder, i.getAttribute('aria-label'), i.name, lab && lab.innerText, wrap && label(wrap)]
          .some(function (t) { return t && t.toLowerCase().indexOf(f) >= 0; });
      });
      if (!el) return 'no field "' + field + '"';
      setValue(el, value);
      return 'set "' + field + '"';
    },
    // the open modal: title text and its buttons
    dialog: function () {
      var d = dialogEl();
      return d ? short(d.innerText, 300) + ' || buttons: ' + names(clickables(d)) : 'no dialog';
    },
    // one-line page summary: url, title line and visible error text
    state: function () {
      var err = [].slice.call(document.querySelectorAll('body *')).filter(function (e) {
        return e.children.length === 0 && visible(e) && /not a type name|exception|error \d{3}|access denied/i.test(e.innerText || '');
      }).map(function (e) { return short(e.innerText, 120); }).slice(0, 3).join(' || ');
      return location.hash + ' | ' + short((document.querySelector('h1,h2,.tk-title') || {}).innerText, 80) + (err ? ' | ERROR: ' + err : '');
    }
  };
  return 'tk ready';
})();
