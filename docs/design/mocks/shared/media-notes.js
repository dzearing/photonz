// A notes box for anything the user is asked to watch or listen to (Reels,
// Listen). Plain words, and "Mark this moment" stamps the media's current time
// into the note ("[0:13] "), so a note can say "the whistle is off key here".
// Sent to /api/media-note, which saves it and writes it onto the task that
// made the reel or round. Asked for on 2026-11-29: buttons alone could not say
// what was wrong.
//
//   PhotonzNotes.box({ media, where, ref, title, task, side, placeholder }) -> element
(function () {
  function el(tag, cls, text) { var e = document.createElement(tag); if (cls) e.className = cls; if (text != null) e.textContent = text; return e; }
  function stamp(sec) {
    sec = Math.max(0, Math.floor(sec || 0));
    return '[' + Math.floor(sec / 60) + ':' + String(sec % 60).padStart(2, '0') + '] ';
  }
  if (!document.getElementById('mn-style')) {
    var st = document.createElement('style');
    st.id = 'mn-style';
    st.textContent = '.mn-box{display:flex;flex-direction:column;gap:6px}' +
      '.mn-box textarea{font:inherit;font-size:13px;line-height:1.45;color:var(--ink);background:var(--panel);border:1px solid var(--line-soft);' +
      'border-radius:var(--r2);padding:8px 10px;min-height:64px;resize:vertical}' +
      '.mn-row{display:flex;gap:6px;align-items:center;flex-wrap:wrap}' +
      '.mn-row button{font:inherit;font-size:12.5px;color:var(--ink);background:var(--panel);border:1px solid var(--line-soft);border-radius:var(--r2);padding:4px 10px;cursor:pointer}' +
      '.mn-row button.mn-send{background:var(--accent);border-color:var(--accent);color:#fff;font-weight:600}' +
      '.mn-row button:disabled{opacity:.45;cursor:default}' +
      '.mn-said{font-size:12px;color:var(--dim)}' +
      '.mn-sent{font-size:12.5px;color:var(--ink);background:var(--panel);border-left:3px solid var(--accent);padding:4px 8px;border-radius:2px;white-space:pre-wrap}';
    document.head.appendChild(st);
  }
  function box(o) {
    var wrap = el('div', 'mn-box');
    var ta = el('textarea');
    ta.placeholder = o.placeholder || 'What is wrong or right, in your words. "Mark this moment" adds the time.';
    var row = el('div', 'mn-row');
    var mark = el('button', null, 'Mark this moment');
    mark.type = 'button';
    mark.title = 'Adds the playback time to the note, like [0:13]';
    mark.addEventListener('click', function () {
      var t = o.media ? o.media.currentTime : 0;
      var pre = ta.value && !/\n$/.test(ta.value) ? '\n' : '';
      ta.value += pre + stamp(t);
      ta.focus();
      ta.selectionStart = ta.selectionEnd = ta.value.length;
    });
    var send = el('button', 'mn-send', 'Send note');
    send.type = 'button';
    var said = el('span', 'mn-said');
    var sent = el('div');
    send.addEventListener('click', function () {
      var text = ta.value.trim();
      if (!text) { said.textContent = 'Write something first.'; return; }
      send.disabled = true; said.textContent = 'Sending…';
      fetch('/api/media-note', { method: 'POST', headers: { 'content-type': 'application/json' },
        body: JSON.stringify({ where: o.where, ref: o.ref, title: o.title, task: o.task, side: o.side, text: text }) })
        .then(function (r) { if (!r.ok) throw new Error(); return r.json(); })
        .then(function (line) {
          sent.appendChild(el('div', 'mn-sent', text));
          ta.value = ''; send.disabled = false;
          said.textContent = line.taskOpen ? 'Sent to the task working on this.' : 'Saved. That task is finished, so the intake window files it.';
        })
        .catch(function () { send.disabled = false; said.textContent = 'Could not send. Try again.'; });
    });
    // A still has no moments to mark.
    if (o.media) row.appendChild(mark);
    row.appendChild(send); row.appendChild(said);
    wrap.appendChild(ta); wrap.appendChild(row); wrap.appendChild(sent);
    wrap.pending = function () { return ta.value.trim(); };
    return wrap;
  }
  window.PhotonzNotes = { box: box, stamp: stamp };
})();
