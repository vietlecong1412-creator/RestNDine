/* Khung chat với trợ lý AI tìm quán (POST /api/assistant/chat, Controllers/AssistantController.cs).
 * Bấm vào nhân vật trên bản đồ để mở. Hội thoại giữ trong sessionStorage (đóng tab là hết); các quán đã được
 * gợi ý giữ trong localStorage để lượt sau ưu tiên quán khác.
 *   AssistantChat.init({ where(): {lat, lng, center}, place(id): {name, open()} | null })
 *   AssistantChat.open() / close() / toggle()
 */
(function () {
    'use strict';

    var LOG_KEY = 'assistantChat', SEEN_KEY = 'assistantSeen';
    var WELCOME = 'Chào bạn! 👋 Cứ nói như nói chuyện: bạn muốn ăn gì, đi với ai, đi bằng gì. ' +
        'Mình sẽ chọn 1–2 chỗ hợp nhất cho bạn, không phải lướt cả trăm quán.';
    var START_CHIPS = ['Trưa nay ăn gì?', 'Cà phê yên tĩnh làm việc', 'Đi nhậu với bạn, xe máy'];

    var hooks = {}, panel, log, chips, form, input, sendBtn, busy = false;
    var msgs = [];   // [{ role: 'user'|'assistant', text, places?, remembered?, error? }]

    function esc(v) {
        return String(v == null ? '' : v).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;')
            .replace(/"/g, '&quot;');
    }
    function km(v) { return v < 1 ? Math.round(v * 1000) + ' m' : String(v).replace('.', ',') + ' km'; }

    function save() {
        try { sessionStorage.setItem(LOG_KEY, JSON.stringify(msgs.slice(-30))); } catch (e) { /* đầy bộ nhớ: bỏ qua */ }
    }
    function seen() {
        try { return JSON.parse(localStorage.getItem(SEEN_KEY) || '[]'); } catch (e) { return []; }
    }
    function addSeen(ids) {
        var s = seen().filter(function (x) { return ids.indexOf(x) < 0; }).concat(ids).slice(-30);
        localStorage.setItem(SEEN_KEY, JSON.stringify(s));
    }

    function bubble(m) {
        var li = document.createElement('li');
        li.className = 'ac-msg ac-' + (m.role === 'user' ? 'user' : 'bot') + (m.error ? ' ac-error' : '');
        var html = '<p>' + esc(m.text) + '</p>';
        (m.places || []).forEach(function (p, i) {
            html += '<button type="button" class="ac-place" data-i="' + i + '">' +
                '<span class="ac-place-name">' + esc(p.name) + '</span>' +
                '<span class="ac-place-meta">📍 ' + km(p.km) + ' · ' +
                (p.tag === 'quen' ? '<b class="ac-tag ac-tag-old">Quán quen</b>' : '<b class="ac-tag ac-tag-new">Chưa đến</b>') +
                '</span>' + (p.reason ? '<span class="ac-place-why">' + esc(p.reason) + '</span>' : '') + '</button>';
        });
        if (m.remembered && m.remembered.length)
            html += '<p class="ac-note">📝 Mình sẽ nhớ: ' + esc(m.remembered.join(', ')) + '</p>';
        li.innerHTML = html;
        li.querySelectorAll('.ac-place').forEach(function (b) {
            b.onclick = function () {
                var p = hooks.place && hooks.place(m.places[+b.dataset.i].id);
                if (!p) return;
                if (matchMedia('(max-width: 768px)').matches) close();   // điện thoại: khung chat che bản đồ
                p.open();
            };
        });
        log.appendChild(li);
        log.scrollTop = log.scrollHeight;
    }

    function setChips(list) {
        chips.innerHTML = '';
        (list || []).forEach(function (t) {
            var b = document.createElement('button');
            b.type = 'button';
            b.className = 'ac-chip';
            b.textContent = t;
            b.onclick = function () { send(t.replace(/^[^\p{L}\d]+/u, '')); };   // bỏ biểu tượng đầu chip
            chips.appendChild(b);
        });
        log.scrollTop = log.scrollHeight;   // hàng nút làm khung ngắn lại, cuộn tiếp để không che quán cuối
    }

    function render() {
        log.innerHTML = '';
        bubble({ role: 'assistant', text: WELCOME });
        msgs.forEach(bubble);
        if (!msgs.length) setChips(START_CHIPS);
    }

    async function send(text) {
        text = (text || '').trim();
        if (!text || busy) return;
        busy = true;
        sendBtn.disabled = true;
        input.value = '';
        setChips([]);
        var me = { role: 'user', text: text };
        msgs.push(me);
        bubble(me);
        var typing = document.createElement('li');
        typing.className = 'ac-msg ac-bot ac-typing';
        typing.innerHTML = '<p><span></span><span></span><span></span><span class="visually-hidden">Đang trả lời…</span></p>';
        log.appendChild(typing);
        log.scrollTop = log.scrollHeight;

        var w = hooks.where ? hooks.where() : {};
        var reply;
        try {
            var res = await fetch('/api/assistant/chat', {
                method: 'POST',
                headers: { 'Content-Type': 'application/json', 'Accept': 'application/json' },
                body: JSON.stringify({
                    // Tin lỗi không gửi lại cho AI
                    messages: msgs.filter(function (m) { return !m.error; }).slice(-12)
                        .map(function (m) { return { role: m.role, text: m.text }; }),
                    lat: w.lat, lng: w.lng, center: !!w.center, seen: seen()
                })
            });
            var d = await res.json().catch(function () { return {}; });
            reply = res.ok
                ? { role: 'assistant', text: d.reply, places: d.places || [], remembered: d.remembered || [], chips: d.quickReplies }
                : { role: 'assistant', text: d.message || 'Mình đang bận, bạn thử lại sau nhé.', error: true };
        } catch (e) {
            reply = { role: 'assistant', text: 'Không kết nối được máy chủ.', error: true };
        }
        typing.remove();
        var chipList = reply.chips;
        delete reply.chips;
        msgs.push(reply);
        save();
        bubble(reply);
        if (reply.places && reply.places.length) addSeen(reply.places.map(function (p) { return p.id; }));
        setChips(chipList);
        busy = false;
        sendBtn.disabled = false;
        input.focus();
    }

    function open() {
        panel.hidden = false;
        log.scrollTop = log.scrollHeight;
        input.focus();
    }
    function close() { panel.hidden = true; }
    function toggle() { if (panel.hidden) open(); else close(); }

    function init(h) {
        hooks = h || {};
        panel = document.createElement('section');
        panel.className = 'ac-panel';
        panel.hidden = true;
        panel.setAttribute('aria-label', 'Trợ lý AI tìm quán');
        panel.innerHTML =
            '<header class="ac-head"><span class="ac-title"><svg class="assistant-ico" viewBox="0 0 48 48" aria-hidden="true">' +
                '<use href="/images/assistant.svg#body"/><use class="hat" href="/images/assistant.svg#hat"/></svg> Trợ lý tìm quán</span>' +
                '<button type="button" class="ac-new" title="Bắt đầu cuộc trò chuyện mới">Trò chuyện mới</button>' +
                '<button type="button" class="ac-close" aria-label="Đóng trợ lý">×</button></header>' +
            '<ol class="ac-log" aria-live="polite"></ol>' +
            '<div class="ac-chips"></div>' +
            '<form class="ac-form"><input type="text" maxlength="300" required autocomplete="off" ' +
                'aria-label="Tin nhắn cho trợ lý" placeholder="Mình muốn ăn…">' +
                '<button type="submit" aria-label="Gửi">➤</button></form>';
        log = panel.querySelector('.ac-log');
        chips = panel.querySelector('.ac-chips');
        form = panel.querySelector('.ac-form');
        input = form.querySelector('input');
        sendBtn = form.querySelector('button');
        form.onsubmit = function (e) { e.preventDefault(); send(input.value); };
        panel.querySelector('.ac-close').onclick = close;
        panel.querySelector('.ac-new').onclick = function () {
            msgs = [];
            save();
            render();
            input.focus();
        };
        panel.addEventListener('keydown', function (e) { if (e.key === 'Escape') close(); });
        try { msgs = JSON.parse(sessionStorage.getItem(LOG_KEY) || '[]'); } catch (e) { msgs = []; }
        document.body.appendChild(panel);
        render();
    }

    window.AssistantChat = { init: init, open: open, close: close, toggle: toggle };
})();
