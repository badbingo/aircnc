(function (global) {
  'use strict';

  function hashParameters(hash) {
    var raw = String(hash || '').replace(/^#/, '');
    if (raw.charAt(0) === '/') return new URLSearchParams();
    var question = raw.indexOf('?');
    return new URLSearchParams(question >= 0 ? raw.slice(question + 1) : raw);
  }

  function callbackMode(search, hash) {
    var query = new URLSearchParams(search || '');
    var fragment = hashParameters(hash);
    var has = function (name) { return query.has(name) || fragment.has(name); };
    if (has('access_token') && has('refresh_token')) return 'implicit';
    if (has('code')) return 'code';
    if (has('error') || has('error_code') || has('error_description')) return 'error';
    return 'empty';
  }

  function nativeCallbackURL(location) {
    var target = new URL('aircnc://auth/callback');
    target.search = location.search || '';
    target.hash = location.hash || '';
    return target.toString();
  }

  function browserCallbackURL(location) {
    var target = new URL('/', location.origin);
    target.search = location.search || '';
    target.hash = location.hash || '';
    return target.toString();
  }

  function webSignInURL(location) {
    var target = new URL('/#/auth', location.origin);
    return target.toString();
  }

  function init() {
    var mode = callbackMode(window.location.search, window.location.hash);
    var openApp = document.getElementById('open-app');
    var continueWeb = document.getElementById('continue-web');
    var webSignIn = document.getElementById('web-sign-in');
    var title = document.getElementById('callback-title');
    var body = document.getElementById('callback-body');
    var zh = /^zh\b/i.test(navigator.language || 'en');

    document.documentElement.lang = zh ? 'zh-Hans' : 'en';
    title.textContent = zh ? '正在完成登录' : 'Completing sign-in';
    openApp.textContent = zh ? '打开 Aircnc App' : 'Open Aircnc App';
    continueWeb.textContent = zh ? '在浏览器中继续' : 'Continue in browser';
    webSignIn.textContent = zh ? '使用邮箱验证码在网页登录' : 'Use an email code on the web';

    openApp.href = nativeCallbackURL(window.location);
    continueWeb.href = browserCallbackURL(window.location);
    webSignIn.href = webSignInURL(window.location);

    if (mode === 'implicit') {
      body.textContent = zh
        ? '正在继续网页登录。如果没有自动跳转，请选择“在浏览器中继续”。'
        : 'Continuing in your browser. Choose “Continue in browser” if nothing happens.';
      openApp.hidden = true;
      webSignIn.hidden = true;
      window.location.replace(continueWeb.href);
      return;
    }

    if (mode === 'code') {
      body.textContent = zh
        ? '请优先打开 Aircnc App 完成安全登录。若尚未安装 App，可在网页选择邮箱验证码登录。'
        : 'Open the Aircnc app to finish securely. If the app is not installed, use an email code on the web.';
      continueWeb.hidden = true;
      return;
    }

    if (mode === 'error') {
      body.textContent = zh
        ? '此登录链接可能已过期或已被使用。请重新发起登录，或在 App 中输入邮件里的验证码。'
        : 'This sign-in link may have expired or already been used. Request a new link or enter the email code in the app.';
      continueWeb.hidden = true;
      return;
    }

    body.textContent = zh
      ? '未发现登录参数。请返回 Aircnc 重新发起登录。'
      : 'No sign-in parameters were found. Return to Aircnc and try signing in again.';
    openApp.hidden = true;
    continueWeb.hidden = true;
  }

  global.AircncAuthCallback = {
    callbackMode: callbackMode,
    nativeCallbackURL: nativeCallbackURL,
    browserCallbackURL: browserCallbackURL,
    webSignInURL: webSignInURL
  };

  if (typeof document !== 'undefined' && typeof window !== 'undefined') init();
})(globalThis);
