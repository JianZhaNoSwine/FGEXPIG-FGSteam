/* FGEXPIG — 交互与动效 */
(function () {
  'use strict';

  var reduced = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
  var $ = function (s, r) { return (r || document).querySelector(s); };
  var $$ = function (s, r) { return Array.prototype.slice.call((r || document).querySelectorAll(s)); };

  function shuffle(arr) {
    var a = arr.slice();
    for (var i = a.length - 1; i > 0; i--) {
      var j = Math.floor(Math.random() * (i + 1));
      var t = a[i]; a[i] = a[j]; a[j] = t;
    }
    return a;
  }

  var media = window.FG_MEDIA || {};
  var fallbackNames = ['JZP2000','JFES110','JFES115','JFES120','JFES130','JFES140','JFES150',
                       'JFES160','JFES170','JFES175','JFES180','JFES190','JFES195','JFES200'];
  var logoNames = media.logos && media.logos.length ? media.logos : fallbackNames;
  var wallNames = media.wallpapers && media.wallpapers.length ? media.wallpapers : fallbackNames;
  var musicNames = media.music && media.music.length ? media.music : ['JZP2000','JFES200','JFES195'];

  /* ── 开场揭幕 ──────────────────────────── */
  var curtain = $('#curtain');
  if (curtain) {
    window.setTimeout(function () { curtain.classList.add('lift'); }, reduced ? 0 : 260);
    window.setTimeout(function () { curtain.style.display = 'none'; }, reduced ? 0 : 1500);
  }

  /* ── 星尘粒子场 ────────────────────────── */
  var canvas = $('#stardust');
  if (canvas && !reduced) {
    var ctx = canvas.getContext('2d');
    var stars = [];
    var cw = 0, ch = 0;
    var mouse = { x: -999, y: -999 };

    function resizeStars() {
      cw = canvas.width = window.innerWidth * Math.min(window.devicePixelRatio || 1, 2);
      ch = canvas.height = window.innerHeight * Math.min(window.devicePixelRatio || 1, 2);
      canvas.style.width = window.innerWidth + 'px';
      canvas.style.height = window.innerHeight + 'px';
      var count = Math.min(180, Math.floor(window.innerWidth / 8));
      stars = [];
      for (var i = 0; i < count; i++) {
        stars.push({
          x: Math.random() * cw, y: Math.random() * ch,
          r: (Math.random() * 1.4 + 0.3) * (window.devicePixelRatio || 1),
          vx: (Math.random() - 0.5) * 0.12, vy: (Math.random() - 0.5) * 0.12,
          a: Math.random() * 0.45 + 0.12,
          hue: Math.random() > 0.82 ? '255,111,174' : (Math.random() > 0.7 ? '139,123,216' : '242,240,236')
        });
      }
    }
    function drawStars() {
      ctx.clearRect(0, 0, cw, ch);
      for (var i = 0; i < stars.length; i++) {
        var s = stars[i];
        s.x += s.vx; s.y += s.vy;
        if (s.x < 0) s.x = cw; if (s.x > cw) s.x = 0;
        if (s.y < 0) s.y = ch; if (s.y > ch) s.y = 0;
        var dx = s.x - mouse.x, dy = s.y - mouse.y;
        var d2 = dx * dx + dy * dy;
        var near = d2 < 22000;
        if (near) { s.x += dx * 0.006; s.y += dy * 0.006; }
        ctx.beginPath();
        ctx.fillStyle = 'rgba(' + s.hue + ',' + (near ? Math.min(1, s.a + 0.35) : s.a) + ')';
        ctx.arc(s.x, s.y, s.r * (near ? 1.6 : 1), 0, Math.PI * 2);
        ctx.fill();
      }
      window.requestAnimationFrame(drawStars);
    }
    resizeStars();
    drawStars();
    window.addEventListener('resize', resizeStars);
    window.addEventListener('mousemove', function (e) {
      mouse.x = e.clientX * (window.devicePixelRatio || 1);
      mouse.y = e.clientY * (window.devicePixelRatio || 1);
    }, { passive: true });
  }

  /* ── 标题逐字揭示 ──────────────────────── */
  var title = $('#stageTitle');
  if (title) {
    var text = title.textContent.trim();
    title.textContent = '';
    text.split('').forEach(function (ch, i) {
      var span = document.createElement('span');
      span.className = 'char';
      span.setAttribute('aria-hidden', 'true');
      span.style.setProperty('--d', (120 + i * 95) + 'ms');
      span.textContent = ch;
      title.appendChild(span);
    });
  }

  /* ── 首屏壁纸幻灯片：复刻 app OpeningMenu ──
     scale(1.3) · ±8% 位移 · 6s 换图 · 8s linear 位移 · 450ms 交叉淡入 */
  var slideHost = $('#stageSlides');
  var counter = $('#slideNow');
  var caption = $('#slideCaption');
  var slideProgress = $('#slideProgress');
  var slideTotal = $('#slideTotal');
  var slideTimer = null;
  var slideStarted = false;
  var SLIDE_MS = 6000;
  var SHIFT = 8;

  function restartSlideProgress() {
    if (!slideProgress) return;
    slideProgress.style.transition = 'none';
    slideProgress.style.transform = 'scaleX(0)';
    void slideProgress.offsetWidth;
    slideProgress.style.transition = 'transform ' + SLIDE_MS + 'ms linear';
    slideProgress.style.transform = 'scaleX(1)';
  }

  function captionOf(name) {
    return name === 'JZP2000' ? 'JZP2000 · 2026 拜年纪' : name + ' · 活动壁纸';
  }
  function setCaption(name) {
    if (!caption) return;
    caption.classList.add('swap');
    window.setTimeout(function () {
      caption.textContent = captionOf(name);
      caption.classList.remove('swap');
    }, 220);
  }
  function offset(axisName, dir, value) {
    return 'scale(1.3) translate3d(' +
      (axisName === 'x' ? (value * dir) + '%' : '0px') + ',' +
      (axisName === 'y' ? (value * dir) + '%' : '0px') + ',0)';
  }

  var slides = [];
  if (slideHost) {
    slides = wallNames.map(function (n, i) {
      var el = document.createElement('div');
      el.className = 'stage-slide';
      el.style.transform = 'scale(1.3)';
      var img = document.createElement('img');
      img.src = '../wallpaper/' + n + '.webp';
      img.alt = '';
      img.decoding = 'async';
      el.appendChild(img);
      if (i !== 0) img.loading = 'lazy';
      slideHost.appendChild(el);
      return el;
    });
  }

  if (slides.length) {
    var current = 0;
    var pool = shuffle(wallNames.map(function (_, i) { return i; }));
    var poolPos = 0;
    var axis = Math.random() > 0.5 ? 'x' : 'y';
    var direction = Math.random() > 0.5 ? 1 : -1;

    function nextIndex() {
      if (poolPos >= pool.length) { pool = shuffle(wallNames.map(function (_, i) { return i; })); poolPos = 0; }
      return pool[poolPos++];
    }
    function playSlide() {
      var idx = nextIndex();
      if (idx === current) idx = nextIndex();
      var incoming = slides[idx];
      var outgoing = slides[current];
      var img = incoming.querySelector('img');
      if (img) img.loading = 'eager';
      incoming.style.transition = 'none';
      incoming.style.transform = offset(axis, direction, -SHIFT);
      void incoming.offsetWidth;
      incoming.style.transition = '';
      incoming.classList.add('active');
      incoming.style.transform = offset(axis, direction, SHIFT);
      incoming.style.zIndex = '2';
      outgoing.style.zIndex = '1';
      window.setTimeout(function () {
        outgoing.classList.remove('active');
        outgoing.style.zIndex = '';
      }, 460);
      current = idx;
      if (counter) counter.textContent = String(idx + 1).padStart(2, '0');
      setCaption(wallNames[idx]);
      restartSlideProgress();
      axis = axis === 'x' ? 'y' : 'x';
      direction = -direction;
    }

    slides[0].classList.add('active');
    slides[0].style.transform = offset(axis, direction, -SHIFT);
    void slides[0].offsetWidth;
    slides[0].style.transform = offset(axis, direction, SHIFT);
    axis = axis === 'x' ? 'y' : 'x';
    direction = -direction;
    if (counter) counter.textContent = '01';
    if (slideTotal) slideTotal.textContent = String(wallNames.length).padStart(2, '0');
    restartSlideProgress();
    if (!reduced) {
      window.setTimeout(function () {
        if (slideStarted) return;
        slideStarted = true;
        playSlide();
        slideTimer = window.setInterval(playSlide, SLIDE_MS);
      }, 2600);
    }
    document.addEventListener('visibilitychange', function () {
      if (!slideTimer && !document.hidden && !reduced) {
        slideStarted = true;
        playSlide();
        restartSlideProgress();
        slideTimer = window.setInterval(playSlide, SLIDE_MS);
      } else if (slideTimer && document.hidden) { window.clearInterval(slideTimer); slideTimer = null; }
    });
  }

  /* ── 首屏入场 ──────────────────────────── */
  var stage = $('.stage');
  if (stage) window.setTimeout(function () {
    stage.classList.add('ready');
    if (title) title.classList.add('ready');
  }, 80);

  /* ── 无缝标语带：两组等宽，接缝无字符断裂 ── */
  var marqueeTrack = $('#marqueeTrack');
  if (marqueeTrack) {
    var words = ['活动视觉','界面导览','社区日常','声景音乐','标志收藏','十二语言'];
    var groupHtml = '';
    words.forEach(function (word) {
      groupHtml += '<span class="marquee-item">' + word + '</span><span class="marquee-dot">✳</span>';
    });
    marqueeTrack.innerHTML = '<div class="marquee-group">' + groupHtml + '</div><div class="marquee-group">' + groupHtml + '</div>';
  }

  /* ── 视觉档案：完整 logo 与壁纸，均不做裁切 ── */
  var logoCount = $('#logoCount');
  if (logoCount) logoCount.textContent = String(logoNames.length).padStart(2, '0');
  var wallCount = $('#wallCount');
  if (wallCount) wallCount.textContent = String(wallNames.length).padStart(2, '0');

  /* 概览数字全部来自资源清单，新增资源后自动变化 */
  var statValues = {
    logos: logoNames.length,
    walls: wallNames.length,
    music: musicNames.length,
    locales: 12
  };
  $$('[data-stat]').forEach(function (el) {
    var v = statValues[el.dataset.stat];
    if (v != null) el.setAttribute('data-count', String(v));
  });

  var logoGallery = $('#logoGallery');
  if (logoGallery) {
    logoGallery.innerHTML = logoNames.map(function (n, i) {
      return '<figure class="logo-tile reveal" style="--i:' + i + '"><img src="../logo/' + n + '.webp" alt="' + n + ' 活动标志" loading="lazy"><figcaption>' + n + '</figcaption></figure>';
    }).join('');
    if (!reduced && window.matchMedia('(hover: hover)').matches) {
      logoGallery.addEventListener('pointermove', function (e) {
        var r = logoGallery.getBoundingClientRect();
        logoGallery.style.setProperty('--mx', ((e.clientX - r.left) / r.width * 100).toFixed(1) + '%');
        logoGallery.style.setProperty('--my', ((e.clientY - r.top) / r.height * 100).toFixed(1) + '%');
      }, { passive: true });
    }
  }
  var wallGallery = $('#wallGallery');
  if (wallGallery) {
    wallGallery.innerHTML = wallNames.map(function (n, i) {
      return '<figure class="wall-tile reveal" style="--i:' + i + '"><img src="../wallpaper/' + n + '.webp" alt="' + n + ' 活动壁纸" loading="lazy"><figcaption>' + n + '</figcaption></figure>';
    }).join('');
  }

  /* ── 标题逐字揭示（保留原有换行） ──────── */
  function splitTitle(el) {
    var nodes = Array.prototype.slice.call(el.childNodes);
    var frag = document.createDocumentFragment();
    nodes.forEach(function (node) {
      if (node.nodeType === 3 && node.nodeValue.trim()) {
        node.nodeValue.split('').forEach(function (ch) {
          if (ch === ' ') { frag.appendChild(document.createTextNode(' ')); return; }
          var s = document.createElement('span');
          s.className = 'ch';
          s.setAttribute('aria-hidden', 'true');
          s.textContent = ch;
          frag.appendChild(s);
        });
      } else {
        frag.appendChild(node.cloneNode(true));
      }
    });
    el.setAttribute('aria-label', el.textContent.replace(/\s+/g, ' ').trim());
    el.innerHTML = '';
    el.appendChild(frag);
  }
  var splitTitles = $$('.split-reveal');
  splitTitles.forEach(splitTitle);
  function showSplit(el) {
    if (!el || el.classList.contains('shown')) return;
    $$('.ch', el).forEach(function (c, i) { c.style.setProperty('--cd', (i * 52) + 'ms'); });
    el.classList.add('shown');
  }

  /* ── 滚动进场 ──────────────────────────── */
  var revealTargets = $$('.reveal');
  if ('IntersectionObserver' in window && !reduced) {
    var io = new IntersectionObserver(function (entries) {
      entries.forEach(function (entry) {
        if (!entry.isIntersecting) return;
        var el = entry.target;
        var siblings = el.parentElement ? $$('.reveal', el.parentElement) : [];
        el.style.setProperty('--d', Math.min(Math.max(0, siblings.indexOf(el)) * 90, 360) + 'ms');
        el.classList.add('in');
        showSplit(el);
        io.unobserve(el);
      });
    }, { threshold: 0.1, rootMargin: '0px 0px -6% 0px' });
    revealTargets.forEach(function (el) { io.observe(el); });
  } else {
    revealTargets.forEach(function (el) { el.classList.add('in'); });
  }

  /* ── 导航：进度、高亮、隐藏 ────────────── */
  var nav = $('#nav');
  var progress = $('#navProgress');
  var navLinks = $$('.nav-links a');
  var railHost = $('#chapterRail');
  var ringFg = $('#readRingFg');
  var ringNum = $('#readRingNum');
  var railLinks = [];
  if (railHost) {
    railHost.innerHTML = [
      ['top','起点'],['archive','视觉'],['discover','探索'],['collect','收藏'],
      ['connect','连接'],['sound','声景'],['extend','扩展'],['download','下载']
    ].map(function (p) {
      return '<a href="#' + p[0] + '" data-rail="' + p[0] + '"><span class="rail-label">' + p[1] + '</span><i class="rail-dot"></i></a>';
    }).join('');
    railLinks = $$('a', railHost);
  }
  var lastY = window.scrollY;
  var ticking = false;
  function onScroll() {
    var y = window.scrollY;
    var max = document.documentElement.scrollHeight - window.innerHeight;
    var ratio = max > 0 ? Math.min(1, Math.max(0, y / max)) : 0;
    if (progress) progress.style.width = (ratio * 100) + '%';
    document.body.classList.toggle('scrolled', y > 200);
    if (ringFg) ringFg.style.strokeDashoffset = String(119.4 * (1 - ratio));
    if (ringNum) ringNum.textContent = String(Math.round(ratio * 100)).padStart(2, '0');
    if (nav) {
      if (y > 240 && y > lastY + 4) nav.classList.add('hidden');
      else if (y < lastY - 4 || y <= 240) nav.classList.remove('hidden');
    }
    lastY = y;
    var current = '';
    $$('.chapter').forEach(function (sec) {
      var r = sec.getBoundingClientRect();
      if (r.top <= window.innerHeight * 0.42 && r.bottom > window.innerHeight * 0.42) current = sec.id;
    });
    navLinks.forEach(function (a) { a.classList.toggle('active', a.dataset.nav === current); });
    railLinks.forEach(function (a) { a.classList.toggle('active', a.dataset.rail === current); });
    /* 滚动兜底：即使 IntersectionObserver 未触发，进入视口的内容也必须可见 */
    revealTargets.forEach(function (el) {
      if (el.classList.contains('in')) return;
      var rr = el.getBoundingClientRect();
      if (rr.top < window.innerHeight * 0.94 && rr.bottom > 0) {
        var siblings = el.parentElement ? $$('.reveal', el.parentElement) : [];
        el.style.setProperty('--d', Math.min(Math.max(0, siblings.indexOf(el)) * 90, 360) + 'ms');
        el.classList.add('in');
        showSplit(el);
      }
    });
    if (!reduced) {
      $$('[data-parallax]').forEach(function (el) {
        var r = el.getBoundingClientRect();
        if (r.bottom < -200 || r.top > window.innerHeight + 200) return;
        var delta = (r.top + r.height / 2 - window.innerHeight / 2) / window.innerHeight;
        var frame = $('.shot-frame', el);
        if (frame) frame.style.setProperty('--py', (delta * parseFloat(el.dataset.parallax) * 1000).toFixed(1) + 'px');
      });
      var bg = $('#statementBg');
      var statement = bg && bg.closest('.statement');
      if (bg && statement) {
        var sr = statement.getBoundingClientRect();
        if (sr.bottom > 0 && sr.top < window.innerHeight) {
          var sd = (sr.top + sr.height / 2 - window.innerHeight / 2) / window.innerHeight;
          bg.style.setProperty('--sy', (-sd * 90).toFixed(1) + 'px');
        }
      }
    }
    ticking = false;
  }
  window.addEventListener('scroll', function () {
    if (!ticking) { window.requestAnimationFrame(onScroll); ticking = true; }
  }, { passive: true });
  onScroll();

  /* ── 数字滚动 ──────────────────────────── */
  var stats = $$('[data-count]');
  if ('IntersectionObserver' in window && !reduced) {
    var statIO = new IntersectionObserver(function (entries) {
      entries.forEach(function (entry) {
        if (!entry.isIntersecting) return;
        var el = entry.target;
        var target = parseInt(el.dataset.count, 10);
        var start = performance.now(), dur = 1600;
        function step(now) {
          var p = Math.min(1, (now - start) / dur);
          el.textContent = String(Math.round(target * (1 - Math.pow(1 - p, 5))));
          if (p < 1) window.requestAnimationFrame(step);
        }
        window.requestAnimationFrame(step);
        statIO.unobserve(el);
      });
    }, { threshold: 0.6 });
    stats.forEach(function (el) { statIO.observe(el); });
  } else {
    stats.forEach(function (el) { el.textContent = el.dataset.count; });
  }

  /* ── 3D 倾斜 ───────────────────────────── */
  if (!reduced && window.matchMedia('(hover: hover)').matches) {
    $$('.shot[data-tilt]').forEach(function (shot) {
      var frame = $('.shot-frame', shot);
      if (!frame) return;
      shot.addEventListener('mousemove', function (e) {
        var r = shot.getBoundingClientRect();
        var px = (e.clientX - r.left) / r.width - 0.5;
        var py = (e.clientY - r.top) / r.height - 0.5;
        frame.style.setProperty('--rx', (-py * 7).toFixed(2) + 'deg');
        frame.style.setProperty('--ry', (px * 9).toFixed(2) + 'deg');
        frame.style.setProperty('--gx', ((px + 0.5) * 100).toFixed(1) + '%');
        frame.style.setProperty('--gy', ((py + 0.5) * 100).toFixed(1) + '%');
      });
      shot.addEventListener('mouseleave', function () {
        frame.style.setProperty('--rx', '0deg');
        frame.style.setProperty('--ry', '0deg');
        frame.style.setProperty('--gx', '50%');
        frame.style.setProperty('--gy', '50%');
      });
    });
  }

  /* ── 光标光晕 ──────────────────────────── */
  var glow = $('#cursorGlow');
  if (glow && !reduced && window.matchMedia('(hover: hover)').matches) {
    var gx = 0, gy = 0, gTick = false;
    document.addEventListener('mousemove', function (e) {
      gx = e.clientX; gy = e.clientY;
      document.body.classList.add('has-cursor');
      if (gTick) return;
      gTick = true;
      window.requestAnimationFrame(function () {
        glow.style.transform = 'translate3d(' + (gx - 260) + 'px,' + (gy - 260) + 'px,0)';
        gTick = false;
      });
    }, { passive: true });
    document.addEventListener('mouseleave', function () { document.body.classList.remove('has-cursor'); });
  }

  /* ── 磁吸按钮 ──────────────────────────── */
  if (!reduced && window.matchMedia('(hover: hover)').matches) {
    $$('.magnetic').forEach(function (btn) {
      btn.addEventListener('mousemove', function (e) {
        var r = btn.getBoundingClientRect();
        btn.style.transform = 'translate3d(' + ((e.clientX - r.left - r.width / 2) * 0.18).toFixed(1) + 'px,' + ((e.clientY - r.top - r.height / 2) * 0.28).toFixed(1) + 'px,0)';
      });
      btn.addEventListener('mouseleave', function () { btn.style.transform = ''; });
    });
  }

  /* ── 聚焦大图 ──────────────────────────── */
  var lb = $('#lightbox'), lbImg = $('#lightboxImg'), lbCap = $('#lightboxCap'), lbClose = $('#lightboxClose');
  var lastFocus = null;
  function openLb(shot) {
    if (!lb || !lbImg || !shot.dataset.full) return;
    lastFocus = document.activeElement;
    lbImg.src = shot.dataset.full;
    var cap = $('figcaption span', shot);
    lbCap.textContent = cap ? cap.textContent : '';
    lb.hidden = false;
    document.body.classList.add('lb-open');
    if (lbClose) lbClose.focus();
  }
  function closeLb() {
    if (!lb || lb.hidden) return;
    lb.hidden = true; lbImg.src = '';
    document.body.classList.remove('lb-open');
    if (lastFocus) lastFocus.focus();
  }
  $$('[data-full]').forEach(function (shot) {
    shot.setAttribute('role', 'button');
    shot.setAttribute('tabindex', '0');
    shot.addEventListener('click', function () { openLb(shot); });
    shot.addEventListener('keydown', function (e) {
      if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); openLb(shot); }
    });
  });
  if (lbClose) lbClose.addEventListener('click', closeLb);
  if (lb) lb.addEventListener('click', function (e) { if (e.target === lb || e.target === lbImg) closeLb(); });
  document.addEventListener('keydown', function (e) { if (e.key === 'Escape') closeLb(); });

  /* ── 声景：稳健播放器 + 双层频谱 ────────── */
  var audio = $('#audio');
  var spCanvas = $('#spectrum');
  var ringCanvas = $('#spectrumRing');
  var toggle = $('#soundToggle');
  var soundIcon = $('#soundIcon');
  var soundTitle = $('#soundTitle');
  var soundStatus = $('#soundStatus');
  var soundHint = $('#soundHint');
  var chipHost = $('#soundChoices');
  var prevBtn = $('#soundPrev');
  var nextBtn = $('#soundNext');
  var muteBtn = $('#soundMute');
  var disc = $('#soundDisc');
  var trackBar = $('#soundTrack');
  var fill = $('#soundFill');
  var knob = $('#soundKnob');
  var curEl = $('#soundCurrent');
  var durEl = $('#soundDuration');

  var tracks = musicNames.slice();
  var trackIndex = 0;
  var audioCtx = null, analyser = null, source = null, freqData = null;
  var graphTried = false;
  var soundVisible = true;

  function fmtTime(s) {
    if (!isFinite(s) || s < 0) return '0:00';
    var m = Math.floor(s / 60), sec = Math.floor(s % 60);
    return m + ':' + (sec < 10 ? '0' : '') + sec;
  }
  function setStatus(t) { if (soundStatus) soundStatus.textContent = t; }
  function setHint(t) {
    if (!soundHint) return;
    soundHint.textContent = t || '';
    soundHint.classList.toggle('show', !!t);
  }
  function updateToggle() {
    var on = !!(audio && !audio.paused && !audio.ended);
    if (soundIcon) soundIcon.textContent = on ? '❚❚' : '▶';
    if (toggle) {
      toggle.setAttribute('aria-label', on ? '暂停音乐' : '播放音乐');
      toggle.classList.toggle('playing', on);
    }
    if (disc) disc.classList.toggle('playing', on);
  }

  if (chipHost) {
    chipHost.innerHTML = tracks.map(function (n, i) {
      return '<button type="button" class="sound-chip' + (i === 0 ? ' active' : '') +
             '" data-track="' + n + '">' + n + '</button>';
    }).join('');
  }
  var chips = $$('.sound-chip');
  if (soundTitle) soundTitle.textContent = tracks[0] || '—';
  updateToggle();

  function markChip(name) {
    chips.forEach(function (c) { c.classList.toggle('active', c.dataset.track === name); });
  }

  /* 音频图只建一次；失败时保留原生输出，确保仍然有声音 */
  function ensureGraph() {
    if (graphTried) return !!audioCtx;
    graphTried = true;
    var AC = window.AudioContext || window.webkitAudioContext;
    if (!AC || !audio) return false;
    try {
      audioCtx = new AC();
      analyser = audioCtx.createAnalyser();
      analyser.fftSize = 256;
      analyser.smoothingTimeConstant = 0.84;
      source = audioCtx.createMediaElementSource(audio);
      source.connect(analyser);
      analyser.connect(audioCtx.destination);
      freqData = new Uint8Array(analyser.frequencyBinCount);
    } catch (err) {
      audioCtx = null; analyser = null; source = null; freqData = null;
    }
    return !!audioCtx;
  }
  function resumeGraph() {
    if (!audioCtx || audioCtx.state === 'running') return Promise.resolve();
    try { return audioCtx.resume().catch(function () {}); }
    catch (err) { return Promise.resolve(); }
  }

  function play(index) {
    if (!audio || !tracks.length) return;
    trackIndex = (index + tracks.length) % tracks.length;
    var name = tracks[trackIndex];
    if (soundTitle) soundTitle.textContent = name;
    markChip(name);
    ensureGraph();
    if (audio.getAttribute('data-track') !== name) {
      audio.setAttribute('data-track', name);
      audio.src = '../music/' + encodeURIComponent(name) + '.mp3';
      audio.load();
      if (fill) fill.style.transform = 'scaleX(0)';
      if (knob) knob.style.left = '0%';
      if (curEl) curEl.textContent = '0:00';
      if (durEl) durEl.textContent = '0:00';
    }
    setHint('');
    setStatus('正在载入旋律…');
    resumeGraph()
      .then(function () { return Promise.resolve(audio.play()); })
      .then(function () { setStatus('正在播放 · 声景'); setHint(''); updateToggle(); })
      .catch(function (err) {
        var msg = err && err.name === 'NotAllowedError'
          ? '浏览器阻止了自动播放，请再点一次播放按钮'
          : (err && err.name === 'NotSupportedError'
            ? '音频格式不受支持，请换一首试试'
            : '音频暂时无法播放，请重试');
        setStatus('点击播放');
        setHint(msg);
        updateToggle();
      });
  }
  function pause() {
    if (!audio) return;
    audio.pause();
    setStatus('已暂停 · 点击继续');
    updateToggle();
  }

  if (audio) {
    audio.volume = 0.9;
    audio.addEventListener('play', function () { setStatus('正在播放 · 声景'); updateToggle(); });
    audio.addEventListener('pause', updateToggle);
    audio.addEventListener('ended', function () { play(trackIndex + 1); });
    audio.addEventListener('loadedmetadata', function () { if (durEl) durEl.textContent = fmtTime(audio.duration); });
    audio.addEventListener('timeupdate', function () {
      var p = audio.duration ? audio.currentTime / audio.duration : 0;
      if (fill) fill.style.transform = 'scaleX(' + p + ')';
      if (knob) knob.style.left = (p * 100) + '%';
      if (curEl) curEl.textContent = fmtTime(audio.currentTime);
      if (trackBar) trackBar.setAttribute('aria-valuenow', String(Math.round(p * 100)));
    });
    audio.addEventListener('error', function () {
      setStatus('加载失败');
      setHint('找不到音频文件：' + (audio.getAttribute('data-track') || '未知曲目'));
      updateToggle();
    });
  }
  if (toggle) toggle.addEventListener('click', function () {
    if (audio.paused || audio.ended) play(trackIndex); else pause();
  });
  if (prevBtn) prevBtn.addEventListener('click', function () { play(trackIndex - 1); });
  if (nextBtn) nextBtn.addEventListener('click', function () { play(trackIndex + 1); });
  if (muteBtn && audio) muteBtn.addEventListener('click', function () {
    audio.muted = !audio.muted;
    muteBtn.classList.toggle('muted', audio.muted);
    muteBtn.textContent = audio.muted ? '♪̸' : '♪';
    muteBtn.setAttribute('aria-label', audio.muted ? '取消静音' : '静音');
  });

  function seekTo(clientX) {
    if (!audio || !trackBar || !isFinite(audio.duration) || audio.duration <= 0) return;
    var r = trackBar.getBoundingClientRect();
    var p = Math.min(1, Math.max(0, (clientX - r.left) / r.width));
    audio.currentTime = p * audio.duration;
  }
  if (trackBar) {
    trackBar.addEventListener('click', function (e) { seekTo(e.clientX); });
    trackBar.addEventListener('keydown', function (e) {
      if (!audio || !isFinite(audio.duration)) return;
      var step = e.shiftKey ? 15 : 5;
      if (e.key === 'ArrowRight' || e.key === 'ArrowUp') { audio.currentTime = Math.min(audio.duration, audio.currentTime + step); e.preventDefault(); }
      if (e.key === 'ArrowLeft' || e.key === 'ArrowDown') { audio.currentTime = Math.max(0, audio.currentTime - step); e.preventDefault(); }
      if (e.key === 'Home') { audio.currentTime = 0; e.preventDefault(); }
      if (e.key === 'End') { audio.currentTime = audio.duration; e.preventDefault(); }
    });
  }

  /* 曲目全量平铺，点击即播，无拖动浏览 */
  chips.forEach(function (chip) {
    chip.addEventListener('click', function () { play(tracks.indexOf(chip.dataset.track)); });
  });

  /* 双层可视化：底部频谱柱 + 背景呼吸光环，仅在本区可见时绘制 */
  var spCtx = null, ringCtx = null, spW = 0, spH = 360, ringSize = 0;
  function getCtx(canvas, isRing) {
    if (!canvas) return null;
    if (isRing) { if (!ringCtx) ringCtx = canvas.getContext('2d'); return ringCtx; }
    if (!spCtx) spCtx = canvas.getContext('2d');
    return spCtx;
  }
  function sizeSpectrum() {
    var dpr = Math.min(window.devicePixelRatio || 1, 2);
    spW = window.innerWidth; spH = 360;
    if (spCanvas) {
      spCanvas.width = Math.round(spW * dpr);
      spCanvas.height = Math.round(spH * dpr);
      var c = getCtx(spCanvas, false);
      if (c) c.setTransform(dpr, 0, 0, dpr, 0, 0);
    }
    if (ringCanvas) {
      ringSize = Math.min(window.innerWidth * 0.66, 760);
      ringCanvas.width = Math.round(ringSize * dpr);
      ringCanvas.height = Math.round(ringSize * dpr);
      var rc = getCtx(ringCanvas, true);
      if (rc) rc.setTransform(dpr, 0, 0, dpr, 0, 0);
    }
  }
  function drawSpectrum() {
    window.requestAnimationFrame(drawSpectrum);
    if (reduced || !soundVisible) return;
    var c = getCtx(spCanvas, false), rc = getCtx(ringCanvas, true);
    if (!c && !rc) return;
    var data = null;
    if (analyser && freqData && audio && !audio.paused) {
      try { analyser.getByteFrequencyData(freqData); data = freqData; } catch (err) { data = null; }
    }
    var t = performance.now() * 0.001;

    if (c) {
      c.clearRect(0, 0, spW, spH);
      var bars = 72, bw = spW / bars;
      for (var i = 0; i < bars; i++) {
        var v = data ? data[i] / 255 : 0;
        var idle = 0.03 + 0.022 * Math.sin(t * 1.5 + i * 0.26);
        var bh = Math.max(2, Math.max(v, idle) * spH * 0.72);
        var grad = c.createLinearGradient(0, spH, 0, spH - bh);
        grad.addColorStop(0, 'rgba(255,111,174,0.86)');
        grad.addColorStop(0.55, 'rgba(139,123,216,0.62)');
        grad.addColorStop(1, 'rgba(242,240,236,0.16)');
        c.fillStyle = grad;
        c.fillRect(i * bw + bw * 0.16, spH - bh, bw * 0.68, bh);
        if (v > 0.28) {
          c.fillStyle = 'rgba(255,255,255,' + (v * 0.55).toFixed(2) + ')';
          c.fillRect(i * bw + bw * 0.16, spH - bh, bw * 0.68, 1.5);
        }
      }
    }

    if (rc && ringSize) {
      rc.clearRect(0, 0, ringSize, ringSize);
      var cx = ringSize / 2, cy = ringSize / 2, base = ringSize * 0.28, pts = 128;
      var len = data ? data.length : 64;
      for (var layer = 0; layer < 3; layer++) {
        rc.beginPath();
        for (var j = 0; j <= pts; j++) {
          var a = (j / pts) * Math.PI * 2;
          var idx = Math.floor((j / pts) * len) % len;
          var vv = data ? data[idx] / 255 : 0;
          var idleV = 0.05 + 0.045 * Math.sin(t * 0.85 + a * 3 + layer);
          var r = base + layer * 17 + Math.max(vv, idleV) * (40 + layer * 15);
          var x = cx + Math.cos(a) * r, y = cy + Math.sin(a) * r;
          if (j === 0) rc.moveTo(x, y); else rc.lineTo(x, y);
        }
        rc.closePath();
        rc.strokeStyle = ['rgba(255,111,174,0.46)','rgba(139,123,216,0.32)','rgba(242,240,236,0.14)'][layer];
        rc.lineWidth = layer === 0 ? 1.6 : 1;
        rc.stroke();
      }
    }
  }
  if (spCanvas || ringCanvas) {
    sizeSpectrum();
    window.addEventListener('resize', sizeSpectrum);
    drawSpectrum();
  }
  if ('IntersectionObserver' in window) {
    var soundSection = $('#sound');
    if (soundSection) new IntersectionObserver(function (entries) {
      soundVisible = entries[0].isIntersecting;
    }, { rootMargin: '180px' }).observe(soundSection);
  }
})();
