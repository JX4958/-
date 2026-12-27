// 学校统一认证的滑块验证码（longbow.slidercaptcha）只挂了 slider.touchstart +
// document.touchmove，且取坐标直接读 e.touches[0]。鸿蒙 WebView 派发给页面的触摸序列
// 在部分机型上 touches 为空，脚本第一行就抛异常，滑块一格都不动，登录就卡在验证弹层。
// 这里在页面里补一层桥：把触摸转成同样坐标的鼠标事件，让组件原有的 mousedown/mousemove/mouseup
// 链路接住（组件里 clientX 是有的）。
export const CAPTCHA_SLIDER_FIX_JS: string = `(function () {
  if (window.__sicnuSliderFix) { return; }
  window.__sicnuSliderFix = 1;
  function point(e) {
    var t = (e.touches && e.touches[0]) || (e.changedTouches && e.changedTouches[0]) || e;
    return { x: (t.clientX || 0), y: (t.clientY || 0) };
  }
  function fire(type, p) {
    var ev = new MouseEvent(type, {
      bubbles: true, cancelable: true, view: window,
      clientX: p.x, clientY: p.y, button: 0, buttons: 1
    });
    document.dispatchEvent(ev);
  }
  var dragging = false;
  var startX = 0;
    function patch() {
    var s = document.querySelector('.slidercaptcha .slider');
    if (!s || s.__sicnuFix) { return; }
    s.__sicnuFix = 1;
    s.addEventListener('touchstart', function (e) {
      var p = point(e);
      dragging = true;
      startX = p.x;
      var down = new MouseEvent('mousedown', {
        bubbles: true, cancelable: true, view: window,
        clientX: p.x, clientY: p.y, button: 0, buttons: 1
      });
      s.dispatchEvent(down);
    }, { passive: true });
    document.addEventListener('touchmove', function (e) {
      if (!dragging) { return; }
      var p = point(e);
      // 组件在位移超过 40px 且不越界时才更新，这里不做过滤，原样喂给它。
      fire('mousemove', p);
    }, { passive: true });
    document.addEventListener('touchend', function (e) {
      if (!dragging) { return; }
      dragging = false;
      var p = point(e);
      if (p.x <= startX) { return; }
      fire('mouseup', p);
    }, { passive: true });
  }
  patch();
  setInterval(patch, 250);
  // 登录页里有两个 id 都叫 pwdFromId 的表单，页面用 $(".login-main .loginFromClass").submit()
  // 命中的是空的那个：点「登录」只会被弹回一张新表单。这里改成提交真正填过学号的表单，
  // 并把页面校验时写进 #saltPassword 的密文一起带过去。
  document.addEventListener('click', function (e) {
    var btn = (e.target && e.target.closest) ? e.target.closest('#login_submit') : null;
    if (!btn) { return; }
    var forms = document.querySelectorAll('form.loginFromClass');
    var target = null;
    for (var i = 0; i < forms.length; i++) {
      var u = forms[i].querySelector('input[name=username]');
      if (u && u.value && u.value.replace(/\s/g, '').length > 0) { target = forms[i]; break; }
    }
    if (!target) { return; }
    e.preventDefault();
    e.stopPropagation();
    try { console.log('JW_FIX_CLICK forms=' + forms.length + ' user=' +
      target.querySelector('input[name=username]').value + ' exec=' +
      (target.querySelector('input[name=execution]') || {}).value); } catch (e1) {}
    try {
      if (typeof checkForm === 'function' && !checkForm()) { return; }
    } catch (err) {}
    var salt = document.querySelector('#saltPassword');
    try { console.log('JW_FIX_STATE need=' + (typeof needCaptcha !== 'undefined' ? needCaptcha : '?') +
      ' sw=' + (typeof captchaSwitch !== 'undefined' ? captchaSwitch : '?') +
      ' saltLen=' + ((salt && salt.value) ? salt.value.length : -1)); } catch (e2) {}
    if (salt && salt.value) {
      var pwd = target.querySelector('input[name=password]');
      if (pwd) { pwd.value = salt.value; pwd.removeAttribute('disabled'); }
    }
    // 页面自带的 form.submit() 在鸿蒙 WebView 里会被服务端判成无效请求（弹回空表单、无提示）。
    // 这里改用 fetch 提交同样的字段，再按服务端返回的地址跳转：
    // 需要二次验证就跳到 reAuthCheck 页，正常就给票。
    var exec = (target.querySelector('input[name=execution]') || {}).value || '';
    var user = target.querySelector('input[name=username]').value;
    var body = 'username=' + encodeURIComponent(user) +
      '&password=' + encodeURIComponent(salt ? salt.value : '') +
      '&_eventId=submit&cllt=userNameLogin&dllt=generalLogin&lt=&execution=' + encodeURIComponent(exec);
    fetch('/authserver/login', {
      method: 'POST',
      credentials: 'include',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
      body: body
    }).then(function (r) {
      try { console.log('JW_FIX_POST ' + r.status + ' ' + r.url); } catch (e3) {}
      if (r.url && r.url.indexOf('reAuth') >= 0) {
        location.replace(r.url);
        return null;
      }
      return r.text().then(function (t) {
        try { console.log('JW_FIX_BODY len=' + t.length + ' err=' + (t.indexOf('form-error') >= 0)); } catch (e4) {}
        try {
          var txt = t.replace(/<script[\s\S]*?<\/script>/g, ' ')
            .replace(/<style[\s\S]*?<\/style>/g, ' ')
            .replace(/<[^>]+>/g, ' ').replace(/\s+/g, ' ').trim();
          console.log('JW_FIX_TEXT ' + txt.slice(0, 260));
        } catch (e7) {}
        location.reload();
      });
    }).catch(function (e5) {
      try { console.log('JW_FIX_FAIL ' + e5); } catch (e6) {}
      location.reload();
    });
  }, true);
  try { console.log('JW_FIX_RUN:' + location.pathname); } catch (e0) {}
})();`;
