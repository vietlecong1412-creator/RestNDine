/* Nhân vật ghim ở góc phải dưới bản đồ: vào trang thì vẫy tay chào; tìm kiếm xong thì nhảy tới chỉ vào ghim
 * của một nơi gần bạn trên bản đồ và nói điểm cộng trong tóm tắt AI của nơi đó (GET /api/places/{id}/ai-summary).
 *   Mascot.init(layout)   gắn vào khung bản đồ (.map-layout, position: relative)
 *   Mascot.suggest(list)  list: [{ id, name, rating, reviewCount,
 *                                   show(): Promise<phần tử ghim | null>  kéo bản đồ cho ghim ra giữa,
 *                                   highlight(on): làm ghim nảy, open(): mở chi tiết }]
 *   Mascot.home()         huỷ gợi ý đang chạy, tắt hộp thoại, về góc
 * Bấm vào nhân vật: hộp thoại có ô hỏi ("lẩu yên tĩnh dưới 200k") và nút "Hôm nay ăn gì?", gọi
 *   hooks.ask(câu hỏi): Promise<{ results: [nơi như trên + reason] } | { error }>
 *   hooks.spin(): Promise<[nơi như trên]>   (các quán ăn gần đang mở; nhân vật quay rồi chọn một)
 * .mascot đứng yên ở góc (đo vị trí góc từ nó); .mascot-pos dịch chuyển, .mascot-hop nảy, .mascot-fig nhún.
 */
(function () {
    'use strict';

    var SVG = '<svg class="mascot-svg" viewBox="0 0 120 150" aria-hidden="true" focusable="false">' +
        '<ellipse class="m-shadow" cx="60" cy="141" rx="18" ry="4.5"/>' +
        '<g class="m-bob">' +
            '<g class="m-arm m-arm-l"><path d="M30 76 12 92"/><circle cx="11" cy="93" r="5.5"/></g>' +
            '<g class="m-arm m-arm-r"><path d="M90 76 108 92"/><circle cx="109" cy="93" r="5.5"/></g>' +
            '<path class="m-body" d="M60 14A40 40 0 0 1 100 54C100 82 72 108 63 124Q60 130 57 124C48 108 20 82 20 54A40 40 0 0 1 60 14Z"/>' +
            '<ellipse class="m-shine" cx="39" cy="32" rx="7" ry="3.5" transform="rotate(-40 39 32)"/>' +
            '<circle class="m-face" cx="60" cy="56" r="27"/>' +
            '<g class="m-look"><g class="m-eyes">' +
                '<ellipse cx="50" cy="53" rx="4.2" ry="5.6"/><ellipse cx="70" cy="53" rx="4.2" ry="5.6"/>' +
                '<circle class="m-glint" cx="51.6" cy="50.8" r="1.6"/><circle class="m-glint" cx="71.6" cy="50.8" r="1.6"/>' +
            '</g></g>' +
            '<ellipse class="m-cheek" cx="41.5" cy="63" rx="4.5" ry="2.8"/><ellipse class="m-cheek" cx="78.5" cy="63" rx="4.5" ry="2.8"/>' +
            '<path class="m-smile" d="M53.5 63.5Q60 70 66.5 63.5"/>' +
            '<ellipse class="m-mouth" cx="60" cy="66" rx="4" ry="3.4"/>' +
        '</g></svg>';
    var GREETING = 'Xin chào! 👋 Hôm nay bạn muốn đi đâu? Gõ vào ô tìm kiếm, hoặc bấm vào mình để hỏi kiểu “quán lẩu yên tĩnh dưới 200k” nhé.';
    var HIDDEN_KEY = 'mascotHidden';

    var layout, root, pos, hop, fig, bubble, text, live;
    var token = 0;          // tăng mỗi lần gợi ý / về góc: bước bất đồng bộ cũ thấy khác số thì dừng
    var at = [0, 0];        // độ lệch hiện tại so với góc (px)
    var target = null, landed = 0, timer = 0;
    var hooks = {};   // nơi đang chỉ, vị trí cuộn trang lúc tiếp đất
    var reduce = matchMedia('(prefers-reduced-motion: reduce)');

    function esc(v) {
        return String(v == null ? '' : v).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;')
            .replace(/"/g, '&quot;').replace(/'/g, '&#39;');
    }
    function clamp(v, lo, hi) { return Math.max(lo, Math.min(hi, v)); }
    function noop() {}

    // "Món ăn ngon." -> "món ăn ngon." để ghép sau "Khách khen:"; từ viết hoa hết như "BBQ" giữ nguyên
    function lowerFirst(s) {
        return s.length > 1 && s[1] === s[1].toLowerCase() ? s[0].toLowerCase() + s.slice(1) : s;
    }

    function prosOf(id) {
        return fetch('/api/places/' + id + '/ai-summary', { headers: { 'Accept': 'application/json' } })
            .then(function (res) { return res.ok ? res.json() : null; })
            .then(function (d) {
                return ((d && d.analysis && d.analysis.pros) || []).map(function (p) { return p.text; }).filter(Boolean);
            })
            .catch(function () { return []; });
    }

    // Phần khung bản đồ đang thấy trên màn hình (khung có thể dài quá mép dưới màn hình)
    function visibleBox() {
        var L = layout.getBoundingClientRect();
        return { left: Math.max(L.left, 0), right: Math.min(L.right, innerWidth), top: Math.max(L.top, 0), bottom: Math.min(L.bottom, innerHeight) };
    }

    // Nhảy theo đường vòng cung: .mascot-pos đi thẳng tới đích, .mascot-hop nảy lên rồi rơi xuống
    async function move(x, y) {
        var from = at;
        at = [x, y];
        if (from[0] === x && from[1] === y) return;
        if (reduce.matches) { pos.style.translate = x + 'px ' + y + 'px'; return; }
        var crouch = fig.animate([{ scale: '1' }, { scale: '1.12 .82' }], { duration: 140, easing: 'ease-out', fill: 'forwards' });
        await crouch.finished.catch(noop);
        crouch.cancel();
        var d = Math.hypot(x - from[0], y - from[1]), dur = clamp(400 + d * 0.5, 450, 900);
        pos.style.translate = x + 'px ' + y + 'px';
        var fly = pos.animate([{ translate: from[0] + 'px ' + from[1] + 'px' }, { translate: x + 'px ' + y + 'px' }],
            { duration: dur, easing: 'cubic-bezier(.45,.05,.55,.95)' });
        hop.animate([
            { translate: '0 0', easing: 'cubic-bezier(.2,.7,.4,1)' },
            { translate: '0 -' + clamp(d * 0.25, 50, 140) + 'px', offset: 0.5, easing: 'cubic-bezier(.6,0,.8,.3)' },
            { translate: '0 0' }
        ], dur);
        fig.animate([
            { scale: '1.12 .82', rotate: '0deg' },
            { scale: '.92 1.1', rotate: (x < from[0] ? -10 : 10) + 'deg', offset: 0.3 },
            { scale: '1', rotate: '0deg' }
        ], dur);
        await fly.finished.catch(noop);
        fig.animate([{ scale: '1.15 .85' }, { scale: '1' }], { duration: 280, easing: 'cubic-bezier(.3,1.5,.5,1)' });
    }

    function quiet() {
        bubble.classList.remove('show');
        root.classList.remove('talking', 'waving');
    }

    // opens[i]: việc khi bấm nút .mascot-open thứ i (tên nơi) trong hộp thoại
    function say(html, opens) {
        text.innerHTML = html;
        text.querySelectorAll('.mascot-open').forEach(function (b, i) {
            b.onclick = function () { home(); opens[i](); };
        });
        live.textContent = text.textContent;
        // Hộp thoại mở về phía giữa màn hình; phía đó không đủ chỗ thì mở phía kia, vẫn lố thì đẩy vào trong.
        // Tính từ kích thước chứ không đo hộp thoại vì nó có thể đang chạy hiệu ứng ẩn.
        var V = visibleBox(), R = pos.getBoundingClientRect(), w = bubble.offsetWidth;
        var right = R.left + R.width / 2 < (V.left + V.right) / 2;
        if (right && R.left + w > V.right - 4) right = false;
        else if (!right && R.right - w < V.left + 4) right = true;
        var left = right ? R.left : R.right - w;
        bubble.style.setProperty('--dx', (clamp(left, V.left + 4, V.right - 4 - w) - left) + 'px');
        root.classList.toggle('bubble-right', right);
        root.classList.toggle('bubble-below', R.top - 8 - bubble.offsetHeight < V.top + 4);
        root.classList.add('talking');
        bubble.classList.add('show');
        clearTimeout(timer);
        timer = setTimeout(home, 15000);
    }

    // Trang cuộn thật sự (không tính sự kiện cuộn đến trễ) thì ghim trôi khỏi tay (trên máy tính nhân vật dính màn hình)
    function drift() {
        if (Math.abs(scrollY - landed) > 2) home();
    }

    function home() {
        if (!root) return;
        token++;
        clearTimeout(timer);
        quiet();
        root.classList.remove('pointing');
        if (target) { target.highlight(false); target = null; }
        removeEventListener('scroll', drift);
        move(0, 0);
    }

    async function suggest(places) {
        if (!root || root.hidden || !places.length) return;
        var my = ++token;
        places = places.slice();
        for (var i = places.length - 1; i > 0; i--) {   // xáo trộn: mỗi lần tìm có thể chỉ một nơi khác
            var j = Math.floor(Math.random() * (i + 1)), t = places[i];
            places[i] = places[j];
            places[j] = t;
        }
        // Hỏi điểm cộng AI của 3 nơi cùng lúc, lấy nơi đầu tiên có (nơi chưa đủ bài đánh giá thì không có)
        var all = await Promise.all(places.slice(0, 3).map(function (c) { return prosOf(c.id); }));
        if (my !== token) return;
        var k = all.findIndex(function (p) { return p.length; });
        var pick = places[Math.max(k, 0)], pros = all[k] || [];
        quiet();

        if (!await pointAt(pick, my)) return;

        var line = 'Sao bạn không thử đến <button type="button" class="mascot-open">' + esc(pick.name) + '</button>?';
        if (pros.length) {
            line += ' Khách khen: ' + esc(lowerFirst(pros[Math.floor(Math.random() * pros.length)]));
        } else if (pick.rating) {
            line += ' Nơi này được ' + pick.rating.toFixed(1).replace('.', ',') + '★ từ ' +
                (pick.reviewCount || 0).toLocaleString('vi-VN') + ' lượt đánh giá.';
        }
        say(line, [pick.open]);
    }

    // Kéo ghim của pick ra giữa bản đồ rồi nhảy tới chỉ vào; false nếu bị lượt khác cắt ngang
    async function pointAt(pick, my) {
        var pin = await pick.show();   // bản đồ kéo ghim ra giữa
        if (my !== token) return false;
        if (pin) {
            // Đứng bên phải ghim, bàn tay (khoảng 47% chiều cao nhân vật) ngang đầu ghim (khoảng 35% chiều cao ghim)
            var p = pin.getBoundingClientRect(), V = visibleBox(), H = root.getBoundingClientRect();
            var x = clamp(p.right + 2, V.left + 4, V.right - H.width - 4);
            var y = clamp(p.top + p.height * 0.35 - H.height * 0.47, V.top + 4, V.bottom - H.height - 4);
            await move(x - H.left, y - H.top);
            if (my !== token) return false;
            target = pick;
            pick.highlight(true);
            landed = scrollY;
            addEventListener('scroll', drift, { passive: true });
            root.classList.add('pointing');
        }
        return true;
    }

    // ── Bấm vào nhân vật: hỏi bằng câu tự nhiên, hoặc nhờ chọn giúp quán ăn hôm nay ──
    function menu() {
        home();
        var my = token;
        say('Bạn muốn đi đâu? Cứ tả như nói chuyện, ví dụ “lẩu cho 5 người, yên tĩnh, dưới 200k”.' +
            '<form class="mascot-ask"><input type="text" maxlength="300" aria-label="Câu hỏi cho nhân vật" ' +
            'placeholder="Mình muốn…" required><button type="submit">Hỏi</button></form>' +
            '<button type="button" class="mascot-spin">🎲 Hôm nay ăn gì?</button>');
        clearTimeout(timer);   // đang gõ thì không tự tắt
        var form = text.querySelector('.mascot-ask'), input = form.querySelector('input');
        form.onsubmit = function (e) { e.preventDefault(); ask(input.value.trim(), my); };
        text.querySelector('.mascot-spin').onclick = function () { spin(my); };
        input.focus();
    }

    async function ask(q, my) {
        if (!q || !hooks.ask) return;
        say('Để mình nghĩ chút… 🤔');
        clearTimeout(timer);
        var res = await hooks.ask(q);
        if (my !== token) return;
        var list = (res && res.results) || [];
        if (!list.length) {
            say(esc((res && res.error) || 'Mình chưa tìm được chỗ nào hợp. Bạn thử tả khác đi?'));
            return;
        }
        if (!await pointAt(list[0], my)) return;
        var html = 'Hợp với “' + esc(q) + '” nhất là:<ol class="mascot-list">' + list.map(function (r) {
            return '<li><button type="button" class="mascot-open">' + esc(r.name) + '</button>' +
                (r.reason ? ' — ' + esc(lowerFirst(r.reason)) : '') + '</li>';
        }).join('') + '</ol>';
        say(html, list.map(function (r) { return r.open; }));
        clearTimeout(timer);
        timer = setTimeout(home, 30000);   // danh sách dài hơn: cho đọc lâu hơn
    }

    async function spin(my) {
        var list = hooks.spin ? await hooks.spin() : [];
        if (my !== token) return;
        if (!list.length) { say('Quanh đây chưa có quán ăn nào đang mở để mình chọn 😅'); return; }
        var pick = list[Math.floor(Math.random() * list.length)];
        if (!reduce.matches) {
            // Quay: tên quán đổi liên tục, chậm dần rồi dừng
            root.classList.add('waving');
            for (var d = 60; d < 320; d *= 1.18) {
                say('🎲 ' + esc(list[Math.floor(Math.random() * list.length)].name));
                await new Promise(function (r) { setTimeout(r, d); });
                if (my !== token) return;
            }
            root.classList.remove('waving');
        }
        if (!await pointAt(pick, my)) return;
        say('Chốt! Hôm nay ăn ở <button type="button" class="mascot-open">' + esc(pick.name) + '</button> nhé 😋', [pick.open]);
    }

    function init(container, h) {
        layout = container;
        hooks = h || {};
        root = document.createElement('div');
        root.className = 'mascot';
        root.innerHTML =
            '<div class="mascot-pos">' +
                '<div class="mascot-bubble"><p class="mascot-text"></p>' +
                    '<button type="button" class="mascot-close" aria-label="Đóng hộp thoại">×</button></div>' +
                '<div class="mascot-hop"><button type="button" class="mascot-talk" aria-label="Hỏi nhân vật">' +
                    '<span class="mascot-fig">' + SVG + '</span></button>' +
                    '<button type="button" class="mascot-hide" title="Ẩn nhân vật" aria-label="Ẩn nhân vật">×</button></div>' +
            '</div>' +
            '<div class="visually-hidden" role="status"></div>';
        pos = root.querySelector('.mascot-pos');
        hop = root.querySelector('.mascot-hop');
        fig = root.querySelector('.mascot-fig');
        bubble = root.querySelector('.mascot-bubble');
        text = root.querySelector('.mascot-text');
        live = root.querySelector('[role="status"]');
        root.querySelector('.mascot-close').addEventListener('click', home);
        var figBtn = root.querySelector('.mascot-talk');
        figBtn.addEventListener('click', function () {
            if (bubble.classList.contains('show') && text.querySelector('.mascot-ask')) home(); else menu();
        });
        // Nhân vật cử động liên tục nên phải có nút tắt (WCAG 2.2.2); ẩn đến khi đóng tab
        // Ẩn rồi thì để lại nút nhỏ (không cử động) ở góc để gọi nhân vật về
        var show = document.createElement('button');
        show.type = 'button';
        show.className = 'mascot-show';
        show.title = 'Hiện nhân vật';
        show.setAttribute('aria-label', 'Hiện nhân vật');
        show.textContent = '📍';
        function setHidden(h) {
            root.hidden = h;
            show.hidden = !h;
            if (h) sessionStorage.setItem(HIDDEN_KEY, '1'); else sessionStorage.removeItem(HIDDEN_KEY);
        }
        root.querySelector('.mascot-hide').addEventListener('click', function () {
            home();
            setHidden(true);
            show.focus();
        });
        show.addEventListener('click', function () {
            setHidden(false);
            figBtn.focus();
        });
        addEventListener('resize', function () { if (target) home(); });
        setHidden(sessionStorage.getItem(HIDDEN_KEY) === '1');
        layout.appendChild(root);
        layout.appendChild(show);

        setTimeout(function () {
            if (root.hidden || target || bubble.classList.contains('show')) return;
            root.classList.add('waving');
            say(esc(GREETING));
        }, 700);
    }

    window.Mascot = { init: init, suggest: suggest, home: home };
})();
