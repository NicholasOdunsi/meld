// The runtime and the prototype action harness both post goto to their parent.
// Keep each document mounted, including its inputs and scroll position.
export function flowHost(pages: { boardScreenId: string; key: string; document: string }[], csp: string) {
  const data = JSON.stringify(pages).replaceAll("<", "\\u003c");
  return `<!doctype html><meta http-equiv="Content-Security-Policy" content="${csp.replace("frame-src 'none'", "frame-src 'self' about:")}">
<style>body{margin:0}iframe{position:absolute;inset:0;width:100%;height:100%;border:0}</style>
<body><script>(() => {
  const pages = ${data};
  const frames = pages.map((page, i) => {
    const frame = document.createElement('iframe');
    frame.hidden = i !== 0;
    frame.addEventListener('load', () => {
      frame.contentDocument?.addEventListener('click', event => {
        const action = event.target.closest?.('[data-meld-action]');
        if (!action || event.defaultPrevented || action.closest('[data-meld-screen]') || picking || i !== current) return;
        event.preventDefault();
        frame.contentWindow.orion?.goto(action.getAttribute('data-meld-action'));
      });
    });
    frame.srcdoc = page.document;
    document.body.append(frame);
    return frame;
  });
  let current = 0, picking = false;
  const history = [];
  const post = data => window.postMessage({source:'orion-frame', ...data}, '*');
  const send = data => frames[current].contentWindow.postMessage(data, '*');
  window.__orionSnapshot = () => frames[current].contentWindow.__orionSnapshot?.();
  function move(next, back = false) {
    if (next < 0 || next === current) return;
    if (!back) {
      history.push(current);
      if (history.length > 50) history.shift();
    }
    send({source:'orion-host', type:'clear-selection'});
    frames[current].hidden = true;
    current = next;
    frames[current].hidden = false;
    post({type:'flow-moved', boardScreenId:pages[current].boardScreenId});
  }
  window.addEventListener('message', ({source, data}) => {
    if (!data) return;
    if (source === window && data.source === 'orion-host') {
      if (data.type === 'flow-back') {
        const previous = history.pop();
        move(data.boardScreenId ? pages.findIndex(p => p.boardScreenId === data.boardScreenId) : previous ?? -1, true);
      } else if (data.type === 'flow-go') {
        move(pages.findIndex(p => p.boardScreenId === data.boardScreenId));
      } else if (data.type === 'flow-update') {
        const index = pages.findIndex(p => p.boardScreenId === data.boardScreenId);
        if (index >= 0) frames[index].srcdoc = data.document;
      } else {
        if (data.type === 'pick-mode') picking = data.enabled;
        send(data);
      }
      return;
    }
    if (data.source !== 'orion-frame' || source === window) return;
    const index = frames.findIndex(frame => frame.contentWindow === source);
    if (index < 0 || data.type === 'flow-moved') return;
    if (index !== current) {
      if (data.type === 'error' || data.type === 'stuck') post({type:'error', message:'Flow screen unavailable'});
      return;
    }
    if (data.type === 'goto') {
      if (picking) return;
      const next = pages.findIndex(p => p.key === data.screenKey || p.boardScreenId === data.screenKey);
      if (next >= 0) {
        move(next);
        return;
      }
    }
    post(data);
  });
})();</script>`;
}
