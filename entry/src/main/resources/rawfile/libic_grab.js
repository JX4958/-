// 在「已登录」的 libic 页面上下文里跑：页面自己的 cookie + sessionStorage 里的 token 直接复用，
// 应用侧不用重走 CAS。
//
// 接口契约（从 libic 自己的前端 bundle 里扒的，不是猜的）：
//   const api = axios.create({ baseURL: '/ic-web' })
//   api.interceptors.request.use(cfg => { cfg.headers.token = JSON.parse(sessionStorage.userInfo).token })
//   GET  homeMenu/seatTree?sysKind=8        座位树（8=座位 1=研修间 32=考研座位）
//   GET  reserve/record?page=1&pageSize=5   我的预约
//   座位数量字段：openNum（开放）/ useNum（已用）→ 剩余 = openNum - useNum；seatNum 为总座位数
//   信封：{ code, message, data, count }
(function () {
  var base = location.origin + '/ic-web/';
  var out = { done: false, ok: false, log: [], seatTree: null, count: null, own: null };

  function pickToken() {
    try {
      var raw = sessionStorage.getItem('userInfo');
      if (raw) {
        var u = JSON.parse(raw);
        if (u && u.token) { return String(u.token).replace(/^Bearer\s+/i, ''); }
      }
    } catch (e) { }
    try {
      var v = localStorage.getItem('token');
      if (v) { return String(v).replace(/^Bearer\s+/i, ''); }
    } catch (e) { }
    return '';
  }

  function get(path, query, token) {
    var qs = [];
    for (var k in query) {
      if (Object.prototype.hasOwnProperty.call(query, k)) {
        qs.push(encodeURIComponent(k) + '=' + encodeURIComponent(query[k]));
      }
    }
    var url = base + path + (qs.length ? '?' + qs.join('&') : '');
    var headers = { 'lan': '1' };
    if (token) { headers['token'] = token; }
    return fetch(url, { method: 'GET', headers: headers, credentials: 'include' })
      .then(function (r) {
        out.log.push(path + ' HTTP ' + r.status);
        return r.text();
      })
      .then(function (t) {
        out.log.push(path + ' len=' + t.length + ' head=' + t.slice(0, 160));
        try { return JSON.parse(t); } catch (e) { return null; }
      })
      .catch(function (e) {
        out.log.push(path + ' ERR ' + e);
        return null;
      });
  }

  function today() {
    var d = new Date();
    function p(n) { return n < 10 ? '0' + n : '' + n; }
    return d.getFullYear() + '-' + p(d.getMonth() + 1) + '-' + p(d.getDate());
  }

  var token = pickToken();
  out.log.push('token=' + (token ? token.slice(0, 6) + '…' : '空'));

  // sysKind=8 座位是主数据；研修间/考研座位有就一起带回来，没有也无所谓
  get('homeMenu/seatTree', { sysKind: 8 }, token)
    .then(function (r) {
      out.seatTree = r;
      return get('reserve/record', { page: 1, pageSize: 5, beginDate: today(), endDate: today() }, token);
    })
    .then(function (r) {
      out.own = r;
      out.ok = (out.seatTree !== null && out.seatTree.data !== null) || (out.own !== null);
      out.done = true;
      window.__libGrab = JSON.stringify(out);
    })
    .catch(function (e) {
      out.log.push('FATAL ' + e);
      out.done = true;
      window.__libGrab = JSON.stringify(out);
    });

  setTimeout(function () {
    if (!out.done) {
      out.done = true;
      window.__libGrab = JSON.stringify(out);
    }
  }, 12000);

  return 'started';
})();
