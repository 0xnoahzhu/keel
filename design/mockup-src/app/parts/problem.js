/* Keel app kit, part "problem": Help > Note a Problem… writes one sentence of the person into Keel's log, with a picture of the windows and the last minutes complete.
   Fragment overlay: the sheet problem. Prefix pb-. */
(() => {
const FILE = 'Keel Log Dec 4.zip';
const vals = A => {
  const sh = A.st.ui.sheet; if (!sh || sh.id !== 'problem') return {on: false};
  const p = A.st.problem, end = done => {A.do.close('sheet'); A.put('problem', {text: '', pics: true}); if (done) A.put('move', {done: {...done, undo: null}});};
  return {on: true, text: p.text, type: e => A.put('problem', {text: e.target.value}), pics: 'sw' + (p.pics ? ' on' : ''), flip: () => A.put('problem', {pics: !A.st.problem.pics}),
    cancel: () => end(null), save: () => end({title: 'Noted.', text: 'It is in the log, with the last minutes before it.'}),
    file: () => end({title: 'Noted and exported.', text: FILE + ' is in Downloads. It has your orders and amounts, no PIN and no account number.'})};
};
KA.part('problem', {
  init: () => ({text: '', pics: true}), vals,
  cmd: (A, id) => {if (id !== 'noteProblem') return false; A.do.close('aux'); A.do.sheet('problem'); A.after('pb.focus', 40, () => {const el = typeof document !== 'undefined' && document.querySelector('[data-k=pb-text]'); if (el) el.focus();}); return true;},
});
})();
