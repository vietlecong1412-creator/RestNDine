"""Bộ 100 câu hỏi đo trợ lý tìm quán: nhóm | câu hỏi | từ khoá làm bằng chứng khi chấm (regex, có dấu)."""
import json, random
RAW = """
mon|mình muốn ăn bún bò Huế|bún bò
mon|thèm bánh xèo miền Tây|bánh xèo
mon|quán nào có lẩu mắm ngon|lẩu mắm
mon|tìm chỗ ăn cơm tấm sườn bì chả|cơm tấm
mon|ăn hủ tiếu Nam Vang|hủ tiếu|hủ tíu
mon|muốn ăn mì Quảng|mì quảng
mon|có chỗ nào bán bánh canh cua không|bánh canh
mon|ăn ốc với bạn|\\bốc\\b
mon|tìm quán bò né|bò né
mon|mình thèm sushi|sushi
mon|pizza đế mỏng|pizza
mon|đồ nướng Hàn Quốc|hàn quốc|korean|bbq
mon|bún đậu mắm tôm|bún đậu
mon|cháo ếch Singapore|cháo ếch
mon|vịt quay Bắc Kinh|vịt quay
mon|lẩu Thái chua cay|lẩu thái|thái
mon|bánh cuốn nóng|bánh cuốn
mon|bún riêu cua|bún riêu
mon|cà ri Ấn Độ|cà ri|ấn độ|indian
mon|bít tết ngon|bít tết|beefsteak|steak
mon|dimsum buổi sáng|dimsum|dim sum|há cảo
mon|tìm quán phá lấu|phá lấu
mon|cá kèo nướng muối ớt|cá kèo
mon|gỏi cuốn tôm thịt|gỏi cuốn
mon|gà rán giòn|gà rán|fried chicken
mon|bánh mì chảo|bánh mì chảo
mon|súp cua óc heo|súp cua
mon|mì cay cấp 7|mì cay
mon|lươn nướng|lươn
mon|chè Thái hoặc chè khúc bạch|\\bchè\\b
mon|bánh tráng trộn|bánh tráng
mon|bò kho bánh mì|bò kho
mon|cơm gà xối mỡ|cơm gà|gà xối
khongdau|muon an bun cha ha noi|bún chả
khongdau|tim quan lau de|lẩu dê|\\bdê\\b
khongdau|them banh khot|bánh khọt
khongdau|quan com nieu|cơm niêu
khongdau|an bo to|bò tơ
khongdau|bun mam ngon|bún mắm
khongdau|quan ca phe yen tinh de hoc bai|yên tĩnh|học bài|làm việc
khongdau|an do nhat|nhật|sushi|ramen
khongdau|pho ga|phở gà
khongdau|quan nhau gia re|nhậu
khongdau|hot vit lon|vịt lộn
khongdau|an chay|\\bchay\\b
khongdau|chao long|cháo lòng
khongdau|lau hai san tuoi song|lẩu|hải sản
khongdau|banh uot long ga|bánh ướt
khonggian|cà phê yên tĩnh để làm việc|yên tĩnh|làm việc|laptop
khonggian|chỗ hẹn hò lãng mạn|lãng mạn|hẹn hò
khonggian|quán có view sông|view sông|bờ sông|sông
khonggian|quán rooftop ngắm thành phố|rooftop|sân thượng|tầng thượng
khonggian|nhà hàng sang trọng để tiếp khách|sang trọng|tiếp khách|đối tác
khonggian|quán có chỗ cho trẻ em chơi|trẻ em|khu vui chơi|cho bé|trẻ con
khonggian|chỗ tổ chức sinh nhật cho nhóm đông|sinh nhật|nhóm đông|tiệc
khonggian|cà phê sân vườn nhiều cây xanh|sân vườn|cây xanh|nhiều cây
khonggian|quán cà phê có mèo|mèo
khonggian|quán có phòng riêng cho gia đình|phòng riêng|phòng vip
khonggian|chỗ chụp hình sống ảo đẹp|sống ảo|chụp hình|chụp ảnh
khonggian|quán mở khuya sau 12 giờ đêm|khuya|24/24|24h|đêm
khonggian|cà phê có nhạc acoustic|acoustic|nhạc sống|live music
khonggian|quán vỉa hè bình dân|vỉa hè|bình dân
khonggian|quán có máy lạnh mát mẻ|máy lạnh|điều hoà|điều hòa
khonggian|chỗ gửi ô tô thuận tiện|ô tô|xe hơi|đậu xe
khonggian|quán cà phê phong cách vintage cổ điển|vintage|cổ điển|hoài cổ|xưa
kethop|lẩu nướng cho nhóm 6 người|lẩu|nướng
kethop|quán hải sản tươi sống có không gian rộng|hải sản|rộng
kethop|nhà hàng chay yên tĩnh|\\bchay\\b|yên tĩnh
kethop|phở ngon mở cửa sáng sớm|phở|sáng
kethop|quán ăn gia đình có món Bắc|món bắc|bắc|hà nội
kethop|cà phê trứng kiểu Hà Nội|cà phê trứng
kethop|buffet nướng không khói|buffet|nướng
kethop|quán Nhật có phòng riêng|nhật|phòng riêng|phòng vip
kethop|ăn tối lãng mạn món Ý|\\bý\\b|italian|pasta|lãng mạn
kethop|bún bò dưới 60k|bún bò
kethop|trà sữa có chỗ ngồi lâu|trà sữa|ngồi
kethop|quán nhậu có nhạc sống|nhậu|nhạc sống|bia
kethop|đặc sản miền Tây cho khách nước ngoài|miền tây|đặc sản
kethop|bánh ngọt với cà phê kiểu Pháp|bánh ngọt|croissant|pháp
kethop|lẩu bò ăn khuya|lẩu bò|khuya
uongchoi|quán bar có cocktail ngon|cocktail
uongchoi|bia thủ công|craft|thủ công
uongchoi|karaoke cho nhóm bạn|karaoke|hát
uongchoi|chỗ chơi bida|bida|bi-a|bi a|billiard
uongchoi|trà sữa trân châu|trà sữa
uongchoi|cà phê muối|cà phê muối
uongchoi|nước ép sinh tố trái cây|nước ép|sinh tố
uongchoi|rạp chiếu phim|phim|cinema|rạp
uongchoi|chỗ mua sắm có khu ăn uống|mua sắm|trung tâm thương mại|food court|ăn uống
uongchoi|pub xem bóng đá|bóng đá|football|sports
latleo|ăn món gì nóng nóng ngày mưa|lẩu|cháo|phở|nóng
latleo|quán lươn chứ không phải lẩu|lươn
latleo|mình không ăn được hải sản, tìm quán thịt nướng|nướng|thịt|bbq
latleo|món gì cay cay|cay
latleo|đồ ăn vặt cho buổi chiều|ăn vặt
latleo|quán ăn healthy ít dầu mỡ|healthy|salad|lành mạnh|eat clean
latleo|ăn sáng kiểu Sài Gòn xưa|sáng|xưa
latleo|món Huế nhưng không phải bún bò|huế
latleo|quán bán thịt cừu|cừu
latleo|ăn gì cho người già dễ nhai|cháo|mềm|súp
"""
rows = []
for i, line in enumerate(l for l in RAW.strip().splitlines()):
    nhom, q, *ev = line.split("|")
    rows.append({"id": i + 1, "nhom": nhom, "q": q, "ev": "|".join(ev)})
assert len(rows) == 100, len(rows)
rnd = random.Random(2612)  # chia theo nhóm, trước khi xem kết quả nào
by = {}
for r in rows: by.setdefault(r["nhom"], []).append(r)
for l in by.values():
    for r in rnd.sample(l, round(len(l) * .3)): r["thi"] = True
json.dump(rows, open("cau_hoi.json", "w", encoding="utf-8"), ensure_ascii=False, indent=0)
print(len(rows), sum(r.get("thi", False) for r in rows), {k: len(v) for k, v in by.items()})
