import Foundation

/// ページ読み込み時に注入する開発者ツール用スクリプト
/// （コンソール捕捉・fetch/XHR捕捉・要素ピッカー・DOMツリー・リソース一覧）
enum InjectionJS {
    static let source = ##"""
(function(){
  if (window.__devbrowserInstalled) return;
  window.__devbrowserInstalled = true;
  function post(handler, obj){
    try { window.webkit.messageHandlers[handler].postMessage(obj); } catch(e) {}
  }
  function fmt(v){
    if (v === null) return 'null';
    if (v === undefined) return 'undefined';
    if (typeof v === 'string') return v;
    if (v instanceof Error) return v.name + ': ' + v.message;
    if (v instanceof Element) return v.tagName.toLowerCase() + (v.id ? '#'+v.id : '');
    try { var s = JSON.stringify(v); return s === undefined ? String(v) : s; } catch(e) { return String(v); }
  }
  ['log','info','warn','error','debug'].forEach(function(level){
    var orig = (console[level] ? console[level].bind(console) : function(){});
    console[level] = function(){
      var args = Array.prototype.slice.call(arguments);
      post('console', {level: level, text: args.map(fmt).join(' ')});
      orig.apply(null, args);
    };
  });
  window.addEventListener('error', function(e){
    post('console', {level:'error', text: 'Error: ' + (e.message || e.type) + (e.filename ? ' ('+e.filename+':'+e.lineno+')' : '')});
  });
  window.addEventListener('unhandledrejection', function(e){
    post('console', {level:'error', text: 'Unhandled rejection: ' + fmt(e.reason)});
  });

  var seq = 0;
  if (window.fetch) {
    var origFetch = window.fetch;
    window.fetch = function(){
      var id = 'n' + (++seq);
      var input = arguments[0], init = arguments[1] || {};
      var url = (typeof input === 'string') ? input : ((input && input.url) || '');
      var method = (init && init.method) || (input && input.method) || 'GET';
      var t0 = performance.now();
      post('network', {phase:'start', id:id, kind:'fetch', method:method, url:url});
      return origFetch.apply(this, arguments).then(function(res){
        var entry = {phase:'end', id:id, kind:'fetch', method:method, url:url, status:res.status, duration: Math.round(performance.now()-t0)};
        try {
          res.clone().text().then(function(t){ entry.response = t.slice(0, 2000); post('network', entry); }, function(){ post('network', entry); });
        } catch(e) { post('network', entry); }
        return res;
      }, function(err){
        post('network', {phase:'end', id:id, kind:'fetch', method:method, url:url, status:0, duration: Math.round(performance.now()-t0), error: fmt(err)});
        throw err;
      });
    };
  }
  var XHR = window.XMLHttpRequest;
  if (XHR) {
    var openFn = XHR.prototype.open, sendFn = XHR.prototype.send;
    XHR.prototype.open = function(method, url){ this.__db = {id:'n'+(++seq), method: method || 'GET', url: String(url || '')}; return openFn.apply(this, arguments); };
    XHR.prototype.send = function(){
      var self = this, meta = self.__db || {id:'n'+(++seq), method:'GET', url:''};
      var t0 = performance.now();
      post('network', {phase:'start', id:meta.id, kind:'xhr', method:meta.method, url:meta.url});
      self.addEventListener('loadend', function(){
        var entry = {phase:'end', id:meta.id, kind:'xhr', method:meta.method, url:meta.url, status:self.status, duration: Math.round(performance.now()-t0)};
        try { if (self.responseType === '' || self.responseType === 'text') entry.response = String(self.responseText || '').slice(0, 2000); } catch(e) {}
        post('network', entry);
      });
      return sendFn.apply(this, arguments);
    };
  }

  var pickerOn = false, highlighted = null, prevOutline = '';
  function clearHighlight(){ if (highlighted) { highlighted.style.outline = prevOutline; highlighted = null; } }
  function describe(el){
    var attrs = {};
    if (el.attributes) for (var i=0;i<el.attributes.length;i++){ attrs[el.attributes[i].name] = el.attributes[i].value; }
    var cs = window.getComputedStyle(el);
    var styleKeys = ['display','position','color','background-color','font-size','font-weight','margin','padding','width','height','visibility','opacity','z-index'];
    var styles = {};
    styleKeys.forEach(function(k){ styles[k] = cs.getPropertyValue(k); });
    var r = el.getBoundingClientRect();
    var path = [];
    var cur = el;
    while (cur && cur.tagName && path.length < 8) {
      var seg = cur.tagName.toLowerCase();
      if (cur.id) { seg += '#'+cur.id; path.unshift(seg); break; }
      if (cur.className && typeof cur.className === 'string' && cur.className.trim()) seg += '.' + cur.className.trim().split(/\s+/).slice(0,2).join('.');
      path.unshift(seg); cur = cur.parentElement;
    }
    return { tag: el.tagName.toLowerCase(), path: path.join(' > '), attributes: attrs, styles: styles,
             rect: Math.round(r.width)+'x'+Math.round(r.height)+' @ '+Math.round(r.left)+','+Math.round(r.top),
             outerHTML: (el.outerHTML || '').slice(0, 1500) };
  }
  function onPick(e){
    if (!pickerOn) return;
    e.preventDefault(); e.stopPropagation();
    var el = e.target;
    if (!(el instanceof Element)) return;
    clearHighlight();
    highlighted = el; prevOutline = el.style.outline || ''; el.style.outline = '2px solid #ff3b30';
    post('picked', describe(el));
  }
  window.__dbSetPicker = function(on){
    pickerOn = !!on;
    if (on) { document.addEventListener('click', onPick, true); }
    else { document.removeEventListener('click', onPick, true); clearHighlight(); }
  };

  window.__dbDomTree = function(){
    var count = 0, MAX = 1500;
    function walk(el, depth){
      if (count >= MAX) return null;
      count++;
      var node = {tag: el.tagName ? el.tagName.toLowerCase() : '#text', attrs: {}, children: []};
      if (el.attributes) for (var i=0;i<Math.min(el.attributes.length, 12);i++){ node.attrs[el.attributes[i].name] = String(el.attributes[i].value).slice(0,120); }
      if (depth < 14) {
        var kids = el.children || [];
        for (var j=0;j<kids.length && j<60;j++){ var c = walk(kids[j], depth+1); if (c) node.children.push(c); }
      }
      return node;
    }
    var root = walk(document.documentElement, 0);
    return JSON.stringify(root);
  };

  window.__dbResources = function(){
    var out = [];
    try {
      var entries = performance.getEntriesByType('resource');
      for (var i=0;i<entries.length;i++){
        var e = entries[i];
        out.push({name: e.name, type: e.initiatorType || '', duration: Math.round(e.duration), size: e.transferSize || 0, status: (typeof e.responseStatus === 'number') ? e.responseStatus : 0});
      }
    } catch(err) {}
    return JSON.stringify(out);
  };
})();
"""##
}
