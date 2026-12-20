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
  function absUrl(u){
    if (!u) return '';
    try { return new URL(u, location.href).href; } catch(e) { return ''; }
  }
  function srcsetBest(ss){
    if (!ss) return '';
    var best = '', bestW = -1;
    ss.split(',').forEach(function(part){
      var bits = part.trim().split(/\s+/);
      if (!bits[0]) return;
      var w = 0;
      if (bits[1]) {
        var m = bits[1].match(/^([\d.]+)w$/); if (m) w = parseFloat(m[1]);
        var x = bits[1].match(/^([\d.]+)x$/); if (x) w = parseFloat(x[1]) * 1000;
      }
      if (w >= bestW) { bestW = w; best = bits[0]; }
    });
    return best;
  }
  // 要素の中（と要素自身）にある画像URLを集める
  function collectImages(el){
    var out = [], seen = {};
    function add(url, kind, w, h){
      var abs = absUrl(url);
      if (!abs || seen[abs] || abs.indexOf('blob:') === 0) return;
      seen[abs] = true;
      out.push({url: abs, kind: kind, width: w || 0, height: h || 0});
    }
    function fromImg(img){
      add(img.currentSrc || img.src, 'img', img.naturalWidth, img.naturalHeight);
      var best = srcsetBest(img.getAttribute('srcset') || '');
      if (best) add(best, 'srcset', 0, 0);
      ['data-src','data-original','data-lazy-src'].forEach(function(a){
        var v = img.getAttribute(a);
        if (v) add(v, 'lazy', img.naturalWidth, img.naturalHeight);
      });
    }
    if (el.tagName === 'IMG') fromImg(el);
    if (el.tagName === 'VIDEO' && el.poster) add(el.poster, 'poster', el.videoWidth, el.videoHeight);
    if (el.querySelectorAll) {
      var imgs = el.querySelectorAll('img');
      for (var i=0;i<imgs.length && out.length<40;i++) fromImg(imgs[i]);
      var sources = el.querySelectorAll('picture source');
      for (var j=0;j<sources.length && out.length<40;j++){
        var b = srcsetBest(sources[j].getAttribute('srcset') || '');
        if (b) add(b, 'picture', 0, 0);
      }
      var vids = el.querySelectorAll('video[poster]');
      for (var k=0;k<vids.length && out.length<40;k++) add(vids[k].poster, 'poster', vids[k].videoWidth, vids[k].videoHeight);
    }
    try {
      var bg = window.getComputedStyle(el).backgroundImage || '';
      var m, re = /url\(["']?([^"')]+)["']?\)/g;
      while ((m = re.exec(bg)) !== null) add(m[1], 'background', 0, 0);
    } catch(e) {}
    var a = el.closest ? el.closest('a[href]') : null;
    if (a && /\.(png|jpe?g|gif|webp|avif|svg)(\?|#|$)/i.test(a.href)) add(a.href, 'link', 0, 0);
    return out;
  }
  // 要素の中・近くのプレイヤーにある音声/動画URLを集める
  function collectMedia(el){
    var out = [], seen = {};
    function add(url, kind, mime, duration){
      if (!url) return;
      var abs = url.indexOf('blob:') === 0 ? url : absUrl(url);
      if (!abs || seen[abs]) return;
      seen[abs] = true;
      out.push({url: abs, kind: kind, mime: mime || '',
                duration: (duration && isFinite(duration)) ? duration : 0});
    }
    function fromMedia(m){
      var kind = m.tagName === 'AUDIO' ? 'audio' : 'video';
      add(m.currentSrc || m.src, kind, '', m.duration);
      ['data-src','data-url','data-file'].forEach(function(a){
        var v = m.getAttribute(a); if (v) add(v, kind, '', m.duration);
      });
      var sources = m.querySelectorAll ? m.querySelectorAll('source') : [];
      for (var i=0;i<sources.length;i++)
        add(sources[i].src || sources[i].getAttribute('src'), kind,
            sources[i].type || '', m.duration);
    }
    function scan(root){
      if (!root || !root.querySelectorAll) return;
      if (root.tagName === 'AUDIO' || root.tagName === 'VIDEO') fromMedia(root);
      var list = root.querySelectorAll('audio, video');
      for (var i=0;i<list.length && out.length<20;i++) fromMedia(list[i]);
      var links = root.querySelectorAll('a[href]');
      for (var j=0;j<links.length && out.length<20;j++){
        var href = links[j].href || '';
        if (/\.(mp3|m4a|aac|ogg|oga|wav|flac|opus)(\?|#|$)/i.test(href)) add(href, 'audio', '', 0);
        else if (/\.(mp4|mov|webm|m4v|m3u8)(\?|#|$)/i.test(href)) add(href, 'video', '', 0);
      }
    }
    scan(el);
    // プレイヤーの操作部品をタップした場合に備え、祖先を数段さかのぼって探す
    var cur = el;
    for (var depth=0; depth<5 && cur && out.length===0; depth++){
      cur = cur.parentElement;
      if (cur) scan(cur);
    }
    // blob再生（MSE等）のときは、実際に読み込まれたメディアURLを候補に出す
    if (out.length === 0 || out.every(function(m){ return m.url.indexOf('blob:') === 0; })) {
      try {
        var entries = performance.getEntriesByType('resource');
        for (var k=entries.length-1;k>=0 && out.length<20;k--){
          var name = entries[k].name || '';
          if (/\.(mp3|m4a|aac|ogg|oga|wav|flac|opus)(\?|#|$)/i.test(name)) add(name, 'audio', '', 0);
          else if (/\.(mp4|mov|webm|m4v|m3u8)(\?|#|$)/i.test(name)) add(name, 'video', '', 0);
        }
      } catch(e) {}
    }
    return out;
  }
  function describe(el){
    var attrs = {};
    if (el.attributes) for (var i=0;i<el.attributes.length;i++){
      var v = el.attributes[i].value;
      attrs[el.attributes[i].name] = v.length > 200 ? v.slice(0, 200) + '…（' + v.length + '文字）' : v;
    }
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
             images: collectImages(el), media: collectMedia(el),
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

  // ページ内の全画像（img と video poster）
  window.__dbPageImages = function(){
    var out = [], seen = {};
    function add(url, kind, w, h){
      var abs = absUrl(url);
      if (!abs || seen[abs] || abs.indexOf('blob:') === 0) return;
      seen[abs] = true;
      out.push({url: abs, kind: kind, width: w || 0, height: h || 0});
    }
    var imgs = document.images || [];
    for (var i=0;i<imgs.length && out.length<300;i++){
      var img = imgs[i];
      add(img.currentSrc || img.src, 'img', img.naturalWidth, img.naturalHeight);
      var best = srcsetBest(img.getAttribute('srcset') || '');
      if (best) add(best, 'srcset', 0, 0);
      var lazy = img.getAttribute('data-src') || img.getAttribute('data-original');
      if (lazy) add(lazy, 'lazy', img.naturalWidth, img.naturalHeight);
    }
    var vids = document.querySelectorAll('video[poster]');
    for (var j=0;j<vids.length && out.length<300;j++) add(vids[j].poster, 'poster', vids[j].videoWidth, vids[j].videoHeight);
    return JSON.stringify(out);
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
