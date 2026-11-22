/* Khung chi tiết địa điểm kiểu Google Maps (G7b–e).
 * PlacePanel.open(place, opts) — place là phần tử danh sách (có id, name...), opts:
 *   container       phần tử chứa khung
 *   isAuthenticated đã đăng nhập (nút Lưu, Hữu ích)
 *   fallback        ảnh minh hoạ khi ảnh lỗi
 *   distanceText    "1,2 km" nếu đã biết vị trí
 *   onDirections()  vẽ đường tới nơi này
 * Dữ liệu lấy từ GET /api/places/{id}, /reviews; Lưu qua /api/saved.
 */
(function () {
    'use strict';

    var DAY_KEYS = ['CN', 'T2', 'T3', 'T4', 'T5', 'T6', 'T7'];
    var DAY_NAMES = { CN: 'CN', T2: 'T2', T3: 'T3', T4: 'T4', T5: 'T5', T6: 'T6', T7: 'T7' };
    var state = null;

    function esc(v) {
        if (v === null || v === undefined) return '';
        return String(v).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;')
            .replace(/"/g, '&quot;').replace(/'/g, '&#39;');
    }
    function num(n) { return (n || 0).toLocaleString('vi-VN'); }
    function rating1(r) { return r.toFixed(1).replace('.', ','); }
    function stars(rating, cls) {
        var h = '<span class="pp-stars ' + (cls || '') + '">';
        for (var k = 1; k <= 5; k++) {
            var c = rating >= k - 0.25 ? 'full' : (rating >= k - 0.75 ? 'half' : 'empty');
            h += '<span class="pp-star ' + c + '">★</span>';
        }
        return h + '</span>';
    }
    function vnNow() { return new Date(Date.now() + (7 * 60 + new Date().getTimezoneOffset()) * 60000); }

    // "3 tháng trước" từ thời điểm UTC
    function relative(iso) {
        var t = new Date(iso);
        var s = (Date.now() - t.getTime()) / 1000;
        if (s < 3600) return Math.max(1, Math.round(s / 60)) + ' phút trước';
        if (s < 86400) return Math.round(s / 3600) + ' giờ trước';
        var d = s / 86400;
        if (d < 7) return Math.round(d) + ' ngày trước';
        if (d < 30) return Math.round(d / 7) + ' tuần trước';
        if (d < 365) return Math.round(d / 30) + ' tháng trước';
        return Math.round(d / 365) + ' năm trước';
    }

    function api(url, options) {
        return fetch(url, Object.assign({ credentials: 'same-origin', headers: { 'Accept': 'application/json' } }, options || {}))
            .then(function (res) {
                if (res.status === 401) { var e = new Error('auth'); e.auth = true; throw e; }
                if (!res.ok) throw new Error('HTTP ' + res.status);
                return res.json();
            });
    }

    function toast(msg, type) {
        if (typeof window.showToast === 'function') window.showToast(msg, type || 'info');
    }

    // ───────────── Đầu trang + hàng nút ─────────────
    function headerHtml(p) {
        var img = (p.images && p.images.length) ? p.images[0].imageUrl : (p.imageUrl || state.opts.fallback);
        var photoCount = (p.images || []).length;
        var type = p.googleCategory || (p.categories && p.categories[0] ? p.categories[0].name : '');
        var level = p.priceLevel ? ' · ' + '$'.repeat(p.priceLevel) : '';
        var hotelClass = p.hotelInfo && p.hotelInfo.hotel_class ? ' · ' + esc(p.hotelInfo.hotel_class) : '';
        var ratingLine = p.rating
            ? '<span class="pp-rating-num">' + rating1(p.rating) + '</span>' + stars(p.rating) +
              '<a href="#" class="pp-rating-count" data-tab-link="reviews">(' + num(p.reviewCount) + ')</a>'
            : '<span class="pp-muted">Chưa có đánh giá</span>';
        var status = '';
        if (p.businessStatus === 2) status = '<span class="pp-open closed">Tạm thời đóng cửa</span>';
        else if (p.openStatus) {
            var parts = p.openStatus.split(' · ');
            var cls = p.openNow ? (parts[0].indexOf('Sắp đóng') === 0 ? 'soon' : 'open') : 'closed';
            status = '<span class="pp-open ' + cls + '">' + esc(parts[0]) + '</span>' +
                (parts[1] ? '<span class="pp-muted"> · ' + esc(parts.slice(1).join(' · ')) + '</span>' : '');
        }
        return '' +
            '<div class="pp-hero">' +
            '  <img src="' + esc(img) + '" data-fallback="' + esc(state.opts.fallback) + '" alt="" />' +
            (photoCount ? '  <button class="pp-photo-count" data-tab-link="photos">🖼 ' + photoCount + ' ảnh</button>' : '') +
            '</div>' +
            '<div class="pp-head">' +
            '  <h2 class="pp-name">' + esc(p.name) + '</h2>' +
            '  <div class="pp-rating">' + ratingLine + '</div>' +
            '  <div class="pp-type">' + esc(type) + hotelClass + level +
            (state.opts.distanceText ? ' · ' + esc(state.opts.distanceText) : '') + '</div>' +
            (status ? '  <div class="pp-status">' + status + '</div>' : '') +
            '</div>' +
            '<div class="pp-actions">' +
            action('directions', fa('solid fa-diamond-turn-right'), 'Chỉ đường', true) +
            action('save', saveIcon(p.isSaved), p.isSaved ? 'Đã lưu' : 'Lưu', false, p.isSaved) +
            action('share', fa('solid fa-share-nodes'), 'Chia sẻ') +
            actionLink('/Place/Details/' + p.id, fa('solid fa-circle-info'), 'Chi tiết') +
            (p.phoneNumber ? actionLink('tel:' + p.phoneNumber.replace(/\s+/g, ''), fa('solid fa-phone'), 'Gọi') : '') +
            (p.website ? actionLink(p.website, fa('solid fa-globe'), 'Trang web', true) : '') +
            '</div>';
    }
    // Icon cùng một bộ (Font Awesome đã nạp trong _Layout) thay cho ký tự Unicode mỗi cái một nét
    function fa(name) { return '<i class="fa-' + name + '" aria-hidden="true"></i>'; }
    function saveIcon(saved) { return fa((saved ? 'solid' : 'regular') + ' fa-bookmark'); }
    function action(key, icon, label, primary, active) {
        return '<button class="pp-action' + (primary ? ' primary' : '') + (active ? ' active' : '') + '" data-action="' + key + '">' +
            '<span class="pp-action-icon">' + icon + '</span><span class="pp-action-label">' + label + '</span></button>';
    }
    function actionLink(href, icon, label, external) {
        return '<a class="pp-action" href="' + esc(href) + '"' + (external ? ' target="_blank" rel="noopener"' : '') + '>' +
            '<span class="pp-action-icon">' + icon + '</span><span class="pp-action-label">' + label + '</span></a>';
    }

    // ───────────── Tab ─────────────
    function tabs(p) {
        var list = [['overview', 'Tổng quan'], ['reviews', 'Bài đánh giá'], ['about', 'Giới thiệu']];
        if (p.hotelInfo && p.hotelInfo.prices && (p.hotelInfo.prices.offers || []).length) list.push(['prices', 'Giá']);
        if ((p.images || []).length) list.push(['photos', 'Ảnh']);
        return list;
    }

    // ── Tổng quan ──
    function overviewHtml(p) {
        var rows = [];
        if (p.address) rows.push(infoRow('📍', esc(p.address), '<button class="pp-copy" data-copy="' + esc(p.address) + '">Sao chép</button>'));
        if (p.locatedIn) rows.push(infoRow('🏢', 'Nằm trong: ' + esc(p.locatedIn)));
        if ((p.weeklyHours || []).length) rows.push(hoursRow(p));
        else if (p.openingHours) rows.push(infoRow('🕒', esc(p.openingHours)));
        if (p.hotelInfo && (p.hotelInfo.checkin || p.hotelInfo.checkout)) {
            rows.push(infoRow('🛎', 'Nhận phòng: ' + esc(p.hotelInfo.checkin || '—') + ' · Trả phòng: ' + esc(p.hotelInfo.checkout || '—')));
        }
        (p.links || []).forEach(function (l) {
            var label = (l.text || '').trim() || l.href;
            rows.push(infoRow(l.kind === 'menu' ? '🍽' : '🔗', '<a href="' + esc(l.href) + '" target="_blank" rel="noopener">' + esc(label) + '</a>'));
        });
        if (p.website) rows.push(infoRow('🌐', '<a href="' + esc(p.website) + '" target="_blank" rel="noopener">' + esc(p.website.replace(/^https?:\/\/(www\.)?/, '').replace(/\/$/, '')) + '</a>'));
        if (p.phoneNumber) rows.push(infoRow('✆', '<a href="tel:' + esc(p.phoneNumber.replace(/\s+/g, '')) + '">' + esc(p.phoneNumber) + '</a>'));
        if (p.plusCode) rows.push(infoRow('⌗', esc(p.plusCode)));

        var html = '<div class="pp-section pp-info">' + rows.join('') + '</div>';
        html += priceSection(p);
        html += popularSection(p);
        if (p.googleSummary) html += '<div class="pp-section"><p class="pp-summary">' + esc(p.googleSummary) + '</p></div>';
        html += reviewSummarySection(p, true);
        html += aiSection(p.aiAnalysis);
        if ((p.reviewPreview || []).length) {
            html += '<div class="pp-section"><h3 class="pp-h3">Bài đánh giá nổi bật</h3>' +
                p.reviewPreview.map(reviewCard).join('') +
                '<button class="pp-more-btn" data-tab-link="reviews">Xem tất cả ' + num(p.reviewCount) + ' bài đánh giá</button></div>';
        }
        return html;
    }
    // Tóm tắt AI (ai/: Vietnamese_Embedding_v2 phân loại + Qwen3.5-4B viết), CSS .ai-* trong site.css
    function aiSection(a) {
        if (!a || !a.summary) {
            return '<div class="pp-section"><h3 class="pp-h3">✨ Tóm tắt AI</h3><p class="text-muted mb-0">Hiện chưa đủ thông tin để tóm tắt.</p></div>';
        }
        var pct = a.sentimentPct || {};
        var quote = function (id) {
            var q = (a.quotes || []).filter(function (x) { return x.id === id; })[0];
            return q ? '<blockquote>“' + esc(q.text) + '”' + (q.support > 1 ? ' <small>· ' + q.support + ' khách nói tương tự</small>' : '') + '</blockquote>' : '';
        };
        var points = function (list, cls, icon, title) {
            if (!list || !list.length) return '';
            return '<div class="ai-point-col"><div class="ai-point-title">' + title + '</div>' + list.map(function (pt) {
                return '<details class="ai-point ' + cls + '"><summary><span class="ai-point-icon">' + icon + '</span>' +
                    esc(pt.text) + '</summary>' + (pt.quotes || []).map(quote).join('') + '</details>';
            }).join('') + '</div>';
        };
        var aspects = (a.aspects || []).slice(0, 6).map(function (x) {
            return '<div class="ai-aspect"><span class="ai-aspect-label">' + esc(x.label) + '</span>' +
                '<span class="ai-aspect-bar"><span class="pos" style="width:' + x.posPct + '%"></span><span class="neg" style="width:' +
                x.negPct + '%"></span></span><span class="ai-aspect-num" title="' + x.mentions + ' lượt nhắc">' + x.posPct + '% khen</span></div>';
        }).join('');
        var byLlm = a.generatedBy && a.generatedBy !== 'extractive';
        var per = a.period;
        var periodText = per ? ' (' + (per.fromYear === per.toYear ? 'năm ' + per.toYear : per.fromYear + '–' + per.toYear) +
            (per.recent2yPct >= 50 ? ', phần lớn trong 2 năm gần đây' : '') + ')' : '';
        var stale = per && per.recent2y === 0
            ? '<p class="ai-stale">⚠ Các bài đánh giá đều đã hơn 2 năm, thông tin có thể không còn đúng.</p>' : '';
        var trends = (a.trends || []).slice(0, 3).map(function (t) {
            var up = t.direction === 'up', all = t.key === 'overall';
            var text = all ? (up ? 'Khách hài lòng hơn trước (khen ' + t.recentPosPct + '%, trước đó ' + t.olderPosPct + '%)'
                                 : 'Khách kém hài lòng hơn trước (chê ' + t.recentNegPct + '%, trước đó ' + t.olderNegPct + '%)')
                : (up ? esc(t.label) + ' được khen nhiều hơn (khen ' + t.recentPosPct + '%, trước đó ' + t.olderPosPct + '%)'
                      : esc(t.label) + ' bị chê nhiều hơn (chê ' + t.recentNegPct + '%, trước đó ' + t.olderNegPct + '%)');
            return '<div class="ai-trend ' + (up ? 'up' : 'down') + '"><span class="ai-trend-icon">' + (up ? '↗' : '↘') + '</span>' + text + '</div>';
        }).join('');
        return '<div class="pp-section"><h3 class="pp-h3">✨ Tóm tắt AI</h3><div class="ai-box">' + stale +
            '<p class="ai-summary-text">' + esc(a.summary) + '</p>' +
            (trends ? '<div class="ai-trends"><div class="ai-point-title">12 tháng gần đây</div>' + trends + '</div>' : '') +
            '<div class="ai-sent-bar"><span class="pos" style="width:' + (pct.pos || 0) + '%"></span><span class="neu" style="width:' +
            (pct.neu || 0) + '%"></span><span class="neg" style="width:' + (pct.neg || 0) + '%"></span></div>' +
            '<div class="ai-sent-legend"><span><i class="pos"></i>Tích cực ' + (pct.pos || 0) + '%</span><span><i class="neu"></i>Trung lập ' +
            (pct.neu || 0) + '%</span><span><i class="neg"></i>Tiêu cực ' + (pct.neg || 0) + '%</span></div>' +
            '<div class="ai-points">' + points(a.pros, 'pro', '✓', 'Điểm cộng') + points(a.cons, 'con', '✕', 'Điểm trừ') + '</div>' +
            (aspects ? '<div class="ai-aspects">' + aspects + '</div>' : '') +
            '<div class="ai-foot">Từ ' + num(a.reviewCount) + ' bài đánh giá' + periodText + ' · ' + (byLlm ? 'Qwen3.5-4B' : 'trích câu tự động') +
            (a.suspicious ? ' · đã giảm trọng số ' + a.suspicious + ' bài có dấu hiệu bất thường' : '') + '</div>' +
            '</div></div>';
    }
    function infoRow(icon, body, extra) {
        return '<div class="pp-row"><span class="pp-row-icon">' + icon + '</span><div class="pp-row-body">' + body + '</div>' + (extra || '') + '</div>';
    }
    function hoursRow(p) {
        var today = p.weeklyHours[0];
        var status = p.openStatus ? esc(p.openStatus) : (today ? 'Hôm nay: ' + esc(today.text) : '');
        var table = p.weeklyHours.map(function (d) {
            return '<tr class="' + (d.isToday ? 'today' : '') + '"><td>' + esc(d.name) + '</td><td>' + esc(d.text) + '</td></tr>';
        }).join('');
        return '<div class="pp-row pp-hours"><span class="pp-row-icon">🕒</span><div class="pp-row-body">' +
            '<button type="button" class="pp-hours-toggle" aria-expanded="false">' + status + ' <span class="pp-caret">▾</span></button>' +
            '<table class="pp-hours-table" hidden>' + table + '</table></div></div>';
    }
    function priceSection(p) {
        var d = p.priceDetails;
        if (!p.priceText && !d) return '';
        var hist = (d && d.histogram) || [];
        var max = hist.reduce(function (m, h) { return Math.max(m, h.pct || 0); }, 0) || 1;
        var bars = hist.length ? '<div class="pp-price-hist">' + hist.map(function (h) {
            return '<div class="pp-price-row"><span>' + esc(h.range) + '</span><div class="pp-bar"><i style="width:' +
                Math.round((h.pct || 0) / max * 100) + '%"></i></div><span class="pp-muted">' + (h.pct || 0) + '%</span></div>';
        }).join('') + '</div>' : '';
        var unit = p.priceUnit === 'PerNight' ? 'mỗi đêm' : 'mỗi người';
        return '<div class="pp-section"><h3 class="pp-h3">Giá ' + unit + '</h3>' +
            '<div class="pp-price-main">' + esc(p.priceText || (d && d.text) || '') + '</div>' +
            (p.priceReportCount ? '<div class="pp-muted">Do ' + num(p.priceReportCount) + ' người báo cáo</div>' : '') +
            bars + '</div>';
    }
    function popularSection(p) {
        var days = p.popularTimes && p.popularTimes.days;
        if (!days || !Object.keys(days).length) return '';
        var now = vnNow();
        var todayKey = DAY_KEYS[now.getDay()];
        var first = days[todayKey] ? todayKey : Object.keys(days)[0];
        var chips = DAY_KEYS.slice(1).concat(['CN']).filter(function (k) { return days[k]; }).map(function (k) {
            return '<button class="pp-day' + (k === first ? ' active' : '') + '" data-day="' + k + '">' + DAY_NAMES[k] + '</button>';
        }).join('');
        return '<div class="pp-section"><h3 class="pp-h3">Thời gian đông khách</h3>' +
            '<div class="pp-days">' + chips + '</div><div class="pp-popular" data-days=\'' + esc(JSON.stringify(days)) + '\'>' +
            popularBars(days[first], first === todayKey ? now.getHours() : -1) + '</div></div>';
    }
    function popularBars(hours, nowHour) {
        var byHour = {};
        (hours || []).forEach(function (h) { byHour[h[0]] = h[1]; });
        var html = '';
        for (var h = 6; h <= 23; h++) {
            var v = byHour[h] || 0;
            html += '<div class="pp-pop-col' + (h === nowHour ? ' now' : '') + '" title="' + h + ' giờ: ' + v + '%">' +
                '<i style="height:' + Math.max(v, 2) + '%"></i>' + (h % 3 === 0 ? '<span>' + h + 'h</span>' : '<span></span>') + '</div>';
        }
        return html;
    }
    function reviewSummarySection(p, withLink) {
        if (!p.rating) return '';
        var hist = p.histogram || [];
        var total = hist.reduce(function (s, h) { return s + h.count; }, 0) || 1;
        var bars = hist.map(function (h) {
            return '<div class="pp-hist-row"><span>' + h.stars + '</span><div class="pp-bar"><i style="width:' +
                Math.round(h.count / total * 100) + '%"></i></div></div>';
        }).join('');
        var topics = (p.reviewTopics || []).map(function (t) {
            var label = typeof t === 'string' ? t : (t.label || t.text || '');
            var count = typeof t === 'object' && t.count ? ' <b>' + num(t.count) + '</b>' : '';
            return '<button class="pp-topic" data-topic="' + esc(label) + '">' + esc(label) + count + '</button>';
        }).join('');
        return '<div class="pp-section"><h3 class="pp-h3">Tóm tắt bài đánh giá</h3>' +
            '<div class="pp-review-summary"><div class="pp-hist">' + bars + '</div>' +
            '<div class="pp-big-rating"><div class="pp-big-num">' + rating1(p.rating) + '</div>' + stars(p.rating) +
            '<div class="pp-muted">' + num(p.reviewCount) + ' bài đánh giá</div></div></div>' +
            (topics ? '<div class="pp-topics">' + topics + '</div>' : '') +
            (p.googleReviewSummary ? '<p class="pp-summary">' + esc(p.googleReviewSummary) + '</p>' : '') +
            '</div>';
    }

    // ── Thẻ bài đánh giá ──
    function reviewCard(r) {
        var initial = (r.authorName || '?').trim().charAt(0).toUpperCase();
        var hue = 0;
        for (var i = 0; i < (r.authorName || '').length; i++) hue = (hue * 31 + r.authorName.charCodeAt(i)) % 360;
        var content = r.content || '';
        var long = content.length > 280;
        var body = content
            ? '<div class="pp-rv-text' + (long ? ' clamped' : '') + '">' + esc(content) + '</div>' +
              (long ? '<button class="pp-rv-more">Thêm</button>' : '')
            : '';
        var sub = r.subRatings ? Object.keys(r.subRatings).map(function (k) {
            return '<span><b>' + esc(k) + ':</b> ' + esc(r.subRatings[k]) + '</span>';
        }).join(' · ') : '';
        var photos = (r.photos || []).slice(0, 6).map(function (u) {
            return '<a href="' + esc(u.replace(/=w\d+-h\d+[^=]*$/, '=w1200')) + '" target="_blank" rel="noopener"><img loading="lazy" src="' + esc(u) + '" alt="" onerror="this.parentNode.remove()"/></a>';
        }).join('');
        var owner = r.ownerResponse
            ? '<div class="pp-owner"><div class="pp-owner-head">Phản hồi của chủ sở hữu' +
              (r.ownerResponseAt ? ' <span class="pp-muted">· ' + relative(r.ownerResponseAt) + '</span>' : '') + '</div>' +
              '<div class="pp-rv-text clamped">' + esc(r.ownerResponse) + '</div><button class="pp-rv-more">Thêm</button></div>'
            : '';
        return '<div class="pp-review" data-id="' + r.id + '">' +
            '<div class="pp-rv-head"><span class="pp-avatar" style="background:hsl(' + hue + ',55%,45%)">' + esc(initial) + '</span>' +
            '<div><div class="pp-rv-name">' + esc(r.authorName) + (r.source === 'app' ? ' <span class="pp-badge">RestNDine</span>' : '') + '</div>' +
            (r.authorInfo ? '<div class="pp-muted pp-small">' + esc(r.authorInfo) + '</div>' : '') + '</div></div>' +
            '<div class="pp-rv-meta">' + stars(r.rating, 'small') + '<span class="pp-muted pp-small">' + relative(r.createdAt) +
            (r.isEdited ? ' · đã chỉnh sửa' : '') + (r.isTranslated ? ' · đã dịch' : '') + '</span></div>' +
            body + (sub ? '<div class="pp-rv-sub pp-small">' + sub + '</div>' : '') +
            (photos ? '<div class="pp-rv-photos">' + photos + '</div>' : '') +
            '<div class="pp-rv-foot"><button class="pp-like' + (r.votedByMe ? ' active' : '') + '" data-like="' + r.id + '"' +
            (r.isMine ? ' disabled title="Bài của bạn"' : '') + '>👍 <span>' + (r.helpfulCount ? num(r.helpfulCount) : 'Hữu ích') + '</span></button></div>' +
            owner + '</div>';
    }

    // ── Bài đánh giá: sắp xếp, lọc, cuộn vô hạn ──
    function reviewsTabHtml(p) {
        var starChips = [5, 4, 3, 2, 1].map(function (s) {
            return '<button class="pp-chip" data-star="' + s + '">' + s + ' ★</button>';
        }).join('');
        return reviewSummarySection(p, false) +
            '<div class="pp-section pp-review-tools">' +
            '<div class="pp-tool-row"><input type="search" class="pp-rv-search" placeholder="Tìm trong bài đánh giá" />' +
            '<select class="pp-rv-sort"><option value="relevant">Phù hợp nhất</option><option value="newest">Mới nhất</option>' +
            '<option value="highest">Điểm cao nhất</option><option value="lowest">Điểm thấp nhất</option></select></div>' +
            '<div class="pp-chips">' + starChips + '<button class="pp-chip" data-photos="1">📷 Có ảnh</button></div>' +
            '<a class="pp-write" href="/Place/Details/' + p.id + '#reviews">✍ Viết bài đánh giá</a></div>' +
            '<div class="pp-section"><div class="pp-review-list"></div><div class="pp-loading" hidden>Đang tải…</div>' +
            '<div class="pp-end pp-muted" hidden></div></div>';
    }

    function loadReviews(reset) {
        var rv = state.reviews;
        if (rv.loading || (!reset && !rv.hasMore)) return;
        if (reset) { rv.page = 1; rv.hasMore = true; }
        rv.loading = true;
        var root = state.root;
        var list = root.querySelector('.pp-review-list');
        var loading = root.querySelector('.pp-loading');
        var end = root.querySelector('.pp-end');
        if (reset && list) list.replaceChildren();
        if (loading) loading.hidden = false;
        var q = new URLSearchParams({ sort: rv.sort, page: rv.page, pageSize: 10 });
        if (rv.q) q.set('q', rv.q);
        rv.stars.forEach(function (s) { q.append('stars', s); });
        if (rv.withPhotos) q.set('withPhotos', 'true');
        var token = state.token;
        api('/api/places/' + state.place.id + '/reviews?' + q.toString())
            .then(function (page) {
                if (token !== state.token) return;
                rv.hasMore = page.hasMore;
                rv.page += 1;
                var listNow = state.root.querySelector('.pp-review-list');
                if (!listNow) return;
                listNow.insertAdjacentHTML('beforeend', page.items.map(reviewCard).join(''));
                var endNow = state.root.querySelector('.pp-end');
                if (endNow) {
                    endNow.hidden = page.hasMore;
                    endNow.textContent = page.total ? 'Đã hiện ' + num(Math.min(page.total, page.page * page.pageSize)) + ' / ' + num(page.total) + ' bài' : 'Không có bài đánh giá phù hợp.';
                }
            })
            .catch(function () { toast('Không tải được bài đánh giá.', 'error'); })
            .finally(function () {
                rv.loading = false;
                var l = state.root.querySelector('.pp-loading');
                if (l) l.hidden = true;
            });
        if (end) end.hidden = true;
    }

    // ── Giới thiệu ──
    function aboutHtml(p) {
        var groups = p.attributes || [];
        var desc = p.description ? '<div class="pp-section"><p>' + esc(p.description) + '</p></div>' : '';
        if (!groups.length) return desc + '<div class="pp-section pp-muted">Chưa có thông tin giới thiệu.</div>';
        return desc + groups.map(function (g) {
            return '<div class="pp-section"><h3 class="pp-h3">' + esc(g.group) + '</h3><ul class="pp-attrs">' +
                g.items.map(function (i) {
                    return '<li class="' + (i.isAvailable ? 'yes' : 'no') + '"><span>' + (i.isAvailable ? '✓' : '✕') + '</span>' + esc(i.label) + '</li>';
                }).join('') + '</ul></div>';
        }).join('');
    }

    // ── Giá khách sạn ──
    function pricesHtml(p) {
        var hp = p.hotelInfo && p.hotelInfo.prices;
        if (!hp) return '';
        var offers = (hp.offers || []).toSorted(function (a, b) { return (a.price || 0) - (b.price || 0); });
        return '<div class="pp-section"><h3 class="pp-h3">Giá phòng</h3>' +
            '<div class="pp-muted pp-small">' + esc((hp.dates || '').replace(/\s+/g, ' ').trim()) +
            (hp.guests ? ' · ' + esc(String(hp.guests).trim()) + ' khách' : '') + '</div>' +
            '<ul class="pp-offers">' + offers.map(function (o, i) {
                return '<li' + (i === 0 ? ' class="best"' : '') + '><span>' + esc(o.provider) + '</span><b>' + esc(o.text || num(o.price) + ' ₫') + '</b></li>';
            }).join('') + '</ul><div class="pp-muted pp-small">Giá do Google tổng hợp từ các trang đặt phòng tại thời điểm cập nhật dữ liệu.</div></div>';
    }

    // ── Ảnh ──
    function photosHtml(p) {
        var groups = Object.groupBy(p.images || [], function (i) { return i.category || 'Tất cả'; });
        return Object.keys(groups).map(function (g) {
            return '<div class="pp-section"><h3 class="pp-h3">' + esc(g) + '</h3><div class="pp-photo-grid">' +
                groups[g].map(function (i) {
                    return '<a href="' + esc(i.imageUrl) + '" target="_blank" rel="noopener"><img loading="lazy" src="' +
                        esc(i.thumbUrl || i.imageUrl) + '" alt="" onerror="this.parentNode.remove()"/></a>';
                }).join('') + '</div></div>';
        }).join('');
    }

    // ───────────── Dựng & sự kiện ─────────────
    function renderTab(key) {
        var p = state.place;
        state.tab = key;
        state.root.querySelectorAll('.pp-tab').forEach(function (b) {
            var on = b.dataset.tab === key;
            b.setAttribute('aria-selected', on);
            b.tabIndex = on ? 0 : -1;  // Tab vào nhóm tab rơi đúng tab đang chọn, phím mũi tên để chuyển
            if (on) b.scrollIntoView({ block: 'nearest', inline: 'nearest', container: 'nearest' });
        });
        var body = state.root.querySelector('.pp-tab-body');
        body.setAttribute('aria-labelledby', 'pp-tab-' + key);
        body.innerHTML = key === 'overview' ? overviewHtml(p)
            : key === 'reviews' ? reviewsTabHtml(p)
            : key === 'about' ? aboutHtml(p)
            : key === 'prices' ? pricesHtml(p)
            : photosHtml(p);
        if (key === 'reviews') {
            state.reviews = { page: 1, hasMore: true, loading: false, sort: 'relevant', q: '', stars: [], withPhotos: false };
            loadReviews(true);
        }
    }

    // Phím mũi tên / Home / End chuyển tiêu điểm giữa các tab; Enter hoặc Space mới mở tab
    // (không mở ngay khi chuyển tiêu điểm vì tab Bài đánh giá phải tải dữ liệu).
    function onTabKey(e) {
        var tab = e.target.closest('[role="tab"]');
        if (!tab || !state) return;
        var all = Array.prototype.slice.call(state.root.querySelectorAll('[role="tab"]'));
        var i = all.indexOf(tab), next = null;
        if (e.key === 'ArrowRight') next = all[(i + 1) % all.length];
        else if (e.key === 'ArrowLeft') next = all[(i - 1 + all.length) % all.length];
        else if (e.key === 'Home') next = all[0];
        else if (e.key === 'End') next = all[all.length - 1];
        if (!next) return;
        e.preventDefault();
        next.focus();
    }

    function onClick(e) {
        var t = e.target.closest('[data-tab],[data-tab-link],[data-action],[data-copy],.pp-hours-toggle,.pp-day,.pp-rv-more,[data-like],[data-star],[data-photos],[data-topic]');
        if (!t || !state) return;
        var p = state.place;
        if (t.dataset.tab) return renderTab(t.dataset.tab);
        if (t.dataset.tabLink) { e.preventDefault(); return renderTab(t.dataset.tabLink); }
        if (t.dataset.copy !== undefined) {
            navigator.clipboard.writeText(t.dataset.copy).then(function () { toast('📋 Đã sao chép địa chỉ', 'success'); });
            return;
        }
        if (t.classList.contains('pp-hours-toggle')) {
            var table = t.parentNode.querySelector('.pp-hours-table');
            table.hidden = !table.hidden;
            t.classList.toggle('open', !table.hidden);
            t.setAttribute('aria-expanded', !table.hidden);
            return;
        }
        if (t.classList.contains('pp-day')) {
            var wrap = t.closest('.pp-section');
            wrap.querySelectorAll('.pp-day').forEach(function (b) { b.classList.toggle('active', b === t); });
            var chart = wrap.querySelector('.pp-popular');
            var days = JSON.parse(chart.dataset.days);
            var now = vnNow();
            chart.innerHTML = popularBars(days[t.dataset.day], t.dataset.day === DAY_KEYS[now.getDay()] ? now.getHours() : -1);
            return;
        }
        if (t.classList.contains('pp-rv-more')) {
            var text = t.previousElementSibling;
            var open = text.classList.toggle('clamped') === false;
            t.textContent = open ? 'Ẩn bớt' : 'Thêm';
            return;
        }
        if (t.dataset.like) return like(t);
        if (t.dataset.star) {
            t.classList.toggle('active');
            var s = parseInt(t.dataset.star, 10);
            var arr = state.reviews.stars;
            var i = arr.indexOf(s);
            if (i >= 0) arr.splice(i, 1); else arr.push(s);
            return loadReviews(true);
        }
        if (t.dataset.photos) {
            t.classList.toggle('active');
            state.reviews.withPhotos = !state.reviews.withPhotos;
            return loadReviews(true);
        }
        if (t.dataset.topic) {
            renderTab('reviews');
            var input = state.root.querySelector('.pp-rv-search');
            input.value = t.dataset.topic;
            state.reviews.q = t.dataset.topic;
            return loadReviews(true);
        }
        switch (t.dataset.action) {
            case 'directions': if (state.opts.onDirections) state.opts.onDirections(); break;
            case 'save': toggleSave(t); break;
            case 'share': share(p); break;
        }
    }

    function toggleSave(btn) {
        var p = state.place;
        if (!state.opts.isAuthenticated) { toast('Đăng nhập để lưu địa điểm.', 'warning'); return; }
        var saved = btn.classList.contains('active');
        api('/api/saved/' + p.id, { method: saved ? 'DELETE' : 'POST' })
            .then(function (res) {
                var now = res.saved;
                p.isSaved = now;
                document.dispatchEvent(new CustomEvent('pp:saved', { detail: { id: p.id, saved: now } }));
                btn.classList.toggle('active', now);
                btn.querySelector('.pp-action-icon').innerHTML = saveIcon(now);
                btn.querySelector('.pp-action-label').textContent = now ? 'Đã lưu' : 'Lưu';
                toast(now ? '★ Đã lưu vào "Yêu thích"' : 'Đã bỏ lưu', 'success');
            })
            .catch(function (e) { toast(e.auth ? 'Đăng nhập để lưu địa điểm.' : 'Không lưu được, thử lại sau.', 'error'); });
    }

    function like(btn) {
        if (!state.opts.isAuthenticated) { toast('Đăng nhập để bình chọn bài đánh giá hữu ích.', 'warning'); return; }
        api('/api/places/comments/' + btn.dataset.like + '/helpful', { method: 'POST' })
            .then(function (res) {
                btn.classList.toggle('active');
                if (res.helpfulCount !== undefined) btn.querySelector('span').textContent = res.helpfulCount ? num(res.helpfulCount) : 'Hữu ích';
            })
            .catch(function (e) { toast(e.auth ? 'Đăng nhập để bình chọn.' : 'Không bình chọn được.', 'error'); });
    }

    function share(p) {
        var url = location.origin + '/?place=' + p.id;
        var data = { title: p.name, text: p.name + (p.address ? ' — ' + p.address : ''), url: url };
        if (navigator.share) { navigator.share(data).catch(function () { }); return; }
        var gmaps = 'https://www.google.com/maps/search/?api=1&query=' + encodeURIComponent(p.name + ' ' + (p.address || ''));
        navigator.clipboard.writeText(url).then(function () {
            toast('🔗 Đã sao chép link. <a href="' + gmaps + '" target="_blank" rel="noopener">Mở trên Google Maps</a>', 'success');
        });
    }

    function bindInputs() {
        var root = state.root;
        root.addEventListener('change', function (e) {
            if (e.target.classList.contains('pp-rv-sort')) { state.reviews.sort = e.target.value; loadReviews(true); }
        });
        var debounce;
        root.addEventListener('input', function (e) {
            if (!e.target.classList.contains('pp-rv-search')) return;
            clearTimeout(debounce);
            debounce = setTimeout(function () { state.reviews.q = e.target.value.trim(); loadReviews(true); }, 350);
        });
        // Cuộn gần cuối khung thì tải trang bài đánh giá kế tiếp
        root.addEventListener('scroll', function () {
            if (state.tab !== 'reviews') return;
            if (root.scrollTop + root.clientHeight > root.scrollHeight - 400) loadReviews(false);
        }, { passive: true });
        root.addEventListener('error', function (e) {
            var img = e.target;
            if (img.tagName === 'IMG' && img.dataset.fallback && !img.dataset.fallbackDone) {
                img.dataset.fallbackDone = '1';
                img.src = img.dataset.fallback;
            }
        }, true);
    }

    window.PlacePanel = {
        open: function (place, opts) {
            var root = opts.container;
            var token = {};
            state = { place: place, opts: opts, root: root, token: token, tab: 'overview', reviews: null };
            if (!root.dataset.ppBound) {
                root.addEventListener('click', onClick);
                root.addEventListener('keydown', onTabKey);
                bindInputs();
                root.dataset.ppBound = '1';
            }
            root.scrollTop = 0;
            root.innerHTML = '<div class="pp-skeleton"><div class="pp-sk-hero"></div><div class="pp-sk-line w60"></div>' +
                '<div class="pp-sk-line w40"></div><div class="pp-sk-line w80"></div></div>';
            return api('/api/places/' + place.id)
                .then(function (p) {
                    if (state.token !== token) return;
                    state.place = p;
                    root.innerHTML = headerHtml(p) +
                        '<div class="pp-tabs" role="tablist" aria-label="Thông tin địa điểm">' + tabs(p).map(function (t) {
                            return '<button type="button" class="pp-tab" role="tab" id="pp-tab-' + t[0] + '" data-tab="' + t[0] +
                                '" aria-selected="false" tabindex="-1">' + t[1] + '</button>';
                        }).join('') + '</div><div class="pp-tab-body" role="tabpanel" tabindex="0"></div>';
                    renderTab(opts.tab || 'overview');
                })
                .catch(function () {
                    if (state.token !== token) return;
                    root.innerHTML = '<div class="pp-section pp-muted">Không tải được thông tin địa điểm. ' +
                        '<a href="/Place/Details/' + place.id + '">Mở trang chi tiết</a></div>';
                });
        },
        close: function () { state = null; }
    };
})();
