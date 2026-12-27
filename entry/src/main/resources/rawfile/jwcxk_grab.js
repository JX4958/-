/*
 * 课表抓取脚本（在 jwcxk 页面上下文里执行）。
 *
 * 为什么不在应用侧直接请求：jwcxk（树维 EAMS）的会话只活在 WebView 的 Cookie 里，
 * 应用侧 HTTP 客户端重走 SSO 缺 authserver 票据，服务端一律弹回登录页 —— 这正是
 * 「未找到可用学期」的根因（拿到的是登录页 HTML，自然没有学期 option）。
 *
 * 所以让 WebView 自己（已认证的上下文）用 fetch 把四段数据一次取齐：
 *   1. /student/for-std/course-table            学期 <option> 列表
 *   2. /student/home/get-current-teach-week     当前教学周 + 当前学期名
 *   3. /student/for-std/course-table/semester/{id}/print-data?semesterId={id}&hasExperiment=false
 *   4. /student/ws/semester/get/{id}            学期开始日期
 * 结果写进 window.__jwGrab（JSON 字符串），由 ArkTS 侧轮询取走。
 */
(function () {
  window.__jwGrab = '';

  function done(obj) {
    try {
      window.__jwGrab = JSON.stringify(obj);
    } catch (e) {
      window.__jwGrab = '{"ok":false,"err":"stringify failed"}';
    }
  }

  function get(url) {
    return fetch(url, { credentials: 'include' }).then(function (r) {
      return r.text();
    });
  }

  (async function () {
    try {
      var html = await get('/student/for-std/course-table');
      var ids = [];
      var re = /<option value="(\d+)"[^>]*>([^<]+)/g;
      var m;
      while ((m = re.exec(html)) !== null) {
        ids.push([m[1], m[2]]);
      }
      var loginPage = ids.length === 0 && (
        html.indexOf('authserver') >= 0 ||
        html.indexOf('pwdFromId') >= 0 ||
        html.indexOf('统一身份认证') >= 0);

      var wk = null;
      try {
        wk = JSON.parse(await get('/student/home/get-current-teach-week'));
      } catch (e) {
        wk = null;
      }

      var sid = ids.length > 0 ? ids[0][0] : '';
      var label = ids.length > 0 ? ids[0][1] : '';
      if (sid && wk && wk.currentSemester) {
        for (var i = 0; i < ids.length; i++) {
          if (ids[i][1].replace(/\s+/g, '') === String(wk.currentSemester).replace(/\s+/g, '')) {
            sid = ids[i][0];
            label = ids[i][1];
            break;
          }
        }
      }

      var pd = '';
      var start = '';
      if (sid) {
        try {
          pd = await get('/student/for-std/course-table/semester/' + sid +
            '/print-data?semesterId=' + sid + '&hasExperiment=false');
        } catch (e) {
          pd = '';
        }
        try {
          var sd = JSON.parse(await get('/student/ws/semester/get/' + sid));
          start = (sd && sd.startDate) ? String(sd.startDate) : '';
        } catch (e) {
          start = '';
        }
      }

      done({
        ok: true,
        loginPage: loginPage,
        semesterCount: ids.length,
        semesterId: sid,
        label: label,
        week: wk,
        start: start,
        data: pd
      });
    } catch (e) {
      done({ ok: false, err: String(e) });
    }
  })();
})();
