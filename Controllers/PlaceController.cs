using System;
using DACS.Helpers;
using DACS.Models;
using DACS.Repositories;
using DACS.Services;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Identity;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.Mvc.Rendering;
using Microsoft.EntityFrameworkCore;

namespace DACS.Controllers
{
    public class PlaceController : Controller
    {
        private readonly IPlaceRepository _repo;
        private readonly UserManager<IdentityUser> _userManager;
        private readonly DACS.Data.ApplicationDbContext _context;
        private readonly PlaceReviewService _reviews;
        private readonly BannerPaymentService _bannerPayments;

        public PlaceController(
            IPlaceRepository repo,
            UserManager<IdentityUser> userManager,
            DACS.Data.ApplicationDbContext context,
            PlaceReviewService reviews,
            BannerPaymentService bannerPayments)
        {
            _repo = repo;
            _userManager = userManager;
            _context = context;
            _reviews = reviews;
            _bannerPayments = bannerPayments;
        }

        // GET /danh-sach/{token} — danh sách đã lưu được chia sẻ, kèm lộ trình food tour
        [HttpGet("/danh-sach/{token}")]
        public async Task<IActionResult> List(string token, [FromServices] Microsoft.AspNetCore.DataProtection.IDataProtectionProvider dp)
        {
            var view = await DACS.Helpers.SharedList.LoadAsync(token, dp, _context, _repo, _userManager);
            return view == null ? NotFound() : View(view);
        }

        // ─────────────────────────────────────
        // GET: /Place/Details/5
        // ─────────────────────────────────────
        public async Task<IActionResult> Details(int id)
        {
            var place = await _repo.GetByIdAsync(id);
            if (place == null || !PlaceAccess.CanView(place, User)) return NotFound();

            // ── Truyền danh sách commentId mà user hiện tại đã vote xuống View ──
            var currentUserId = _userManager.GetUserId(User);
            if (currentUserId != null)
            {
                var commentIds = place.Comments.Select(c => c.Id).ToList();
                var votedIds = await _context.CommentHelpfulVotes
                    .Where(v => v.UserId == currentUserId && commentIds.Contains(v.CommentId))
                    .Select(v => v.CommentId)
                    .ToListAsync();
                ViewBag.VotedCommentIds = new HashSet<int>(votedIds);
            }
            else
            {
                ViewBag.VotedCommentIds = new HashSet<int>();
            }

            return View(place);
        }

        // GET: /Place/Compare?a=1&b=2 — thiếu b thì chỉ hiện ô chọn nơi thứ hai
        public async Task<IActionResult> Compare(int a, int? b)
        {
            var pa = await _repo.GetByIdAsync(a);
            if (pa == null || !PlaceAccess.CanView(pa, User)) return NotFound();
            ViewBag.First = pa;
            ViewBag.Options = await _context.Places.AsNoTracking()
                .Where(p => p.IsApproved && p.Id != a)
                .OrderBy(p => p.Name)
                .Select(p => new { p.Id, p.Name, p.Address })
                .ToListAsync();
            if (b == null || b == a) return View(null);
            var pb = await _repo.GetByIdAsync(b.Value);
            if (pb == null || !PlaceAccess.CanView(pb, User)) return NotFound();
            return View(PlaceCompare.Build(pa, pb));
        }

        // ─────────────────────────────────────
        // GET: /Place/Create
        // ─────────────────────────────────────
        [Authorize(Roles = "Owner,Admin")]
        public async Task<IActionResult> Create()
        {
            ViewBag.AllCategories = await _context.PlaceCategories.ToListAsync();
            return View();
        }

        // POST: /Place/Create
        [HttpPost]
        [Authorize(Roles = "Owner,Admin")]
        public async Task<IActionResult> Create(Place place, int[] selectedCategoryIds, Microsoft.AspNetCore.Http.IFormFile? image)
        {
            ModelState.Remove("Categories");
            bool hasImage = image != null && image.Length > 0;
            if (hasImage && await ImageUpload.ValidateAsync(image) is string imageError)
                ModelState.AddModelError(string.Empty, imageError);

            if (ModelState.IsValid)
            {
                place.OwnerId = _userManager.GetUserId(User);
                place.IsApproved = User.IsInRole("Admin");

                if (hasImage)
                    place.ImageUrl = await ImageUpload.SaveAsync(image!, "places");

                if (selectedCategoryIds.Length > 0)
                {
                    var categories = await _context.PlaceCategories
                        .Where(c => selectedCategoryIds.Contains(c.Id))
                        .ToListAsync();
                    foreach (var cat in categories)
                        place.Categories.Add(cat);
                }

                await _repo.AddAsync(place);

                if (User.IsInRole("Admin"))
                    return RedirectToAction("Index", "Place", new { area = "Admin" });

                TempData["Success"] = "Yêu cầu thêm địa điểm đã được gửi và đang chờ Admin duyệt.";
                return RedirectToAction("Index", "Home");
            }

            ViewBag.AllCategories = await _context.PlaceCategories.ToListAsync();
            ViewBag.SelectedCategoryIds = selectedCategoryIds;
            return View(place);
        }

        // ─────────────────────────────────────
        // GET: /Place/MyPlaces
        // ─────────────────────────────────────
        [Authorize(Roles = "Owner")]
        public async Task<IActionResult> MyPlaces()
        {
            var userId = _userManager.GetUserId(User);
            var myPlaces = await _repo.GetByOwnerIdAsync(userId!);
            return View(myPlaces);
        }

        // ─────────────────────────────────────
        // GET: /Place/Edit/5
        // ─────────────────────────────────────
        [Authorize(Roles = "Owner,Admin")]
        public async Task<IActionResult> Edit(int id)
        {
            var place = await _repo.GetByIdAsync(id);
            if (place == null || !PlaceAccess.CanManage(place, User))
                return Unauthorized();

            ViewBag.AllCategories = await _context.PlaceCategories.ToListAsync();
            ViewBag.SelectedCategoryIds = place.Categories.Select(c => c.Id).ToArray();
            return View(place);
        }

        // POST: /Place/Edit/5
        [HttpPost]
        [Authorize(Roles = "Owner,Admin")]
        public async Task<IActionResult> Edit(int id, Place updated, int[] selectedCategoryIds, Microsoft.AspNetCore.Http.IFormFile? image)
        {
            if (id != updated.Id) return BadRequest();

            var place = await _repo.GetByIdAsync(id);
            if (place == null || !PlaceAccess.CanManage(place, User))
                return Unauthorized();

            ModelState.Remove("Categories");
            bool hasImage = image != null && image.Length > 0;
            if (hasImage && await ImageUpload.ValidateAsync(image) is string imageError)
                ModelState.AddModelError(string.Empty, imageError);

            if (ModelState.IsValid)
            {
                if (hasImage)
                    place.ImageUrl = await ImageUpload.SaveAsync(image!, "places");

                place.Name         = updated.Name;
                place.Address      = updated.Address;
                place.Description  = updated.Description;
                place.Latitude     = updated.Latitude;
                place.Longitude    = updated.Longitude;
                place.PriceRange   = updated.PriceRange;
                place.PhoneNumber  = updated.PhoneNumber;
                place.StarRating   = updated.StarRating;
                place.Amenities    = updated.Amenities;
                place.OpeningHours = updated.OpeningHours;
                place.Website      = updated.Website;
                place.Tags         = updated.Tags;

                // Cập nhật categories: xóa cũ, thêm mới
                place.Categories.Clear();
                if (selectedCategoryIds.Length > 0)
                {
                    var categories = await _context.PlaceCategories
                        .Where(c => selectedCategoryIds.Contains(c.Id))
                        .ToListAsync();
                    foreach (var cat in categories)
                        place.Categories.Add(cat);
                }

                await _repo.UpdateAsync(place);
                TempData["Success"] = "Cập nhật thông tin địa điểm thành công!";

                if (User.IsInRole("Admin"))
                    return RedirectToAction("Index", "Place", new { area = "Admin" });

                return RedirectToAction(nameof(MyPlaces));
            }

            ViewBag.AllCategories = await _context.PlaceCategories.ToListAsync();
            ViewBag.SelectedCategoryIds = selectedCategoryIds;
            return View(updated);
        }

        // ─────────────────────────────────────
        // GET/POST: /Place/Delete/5
        // ─────────────────────────────────────
        [Authorize(Roles = "Owner,Admin")]
        public async Task<IActionResult> Delete(int id)
        {
            var place = await _repo.GetByIdAsync(id);
            if (place == null || !PlaceAccess.CanManage(place, User))
                return Unauthorized();
            return View(place);
        }

        [HttpPost, ActionName("Delete")]
        [Authorize(Roles = "Owner,Admin")]
        public async Task<IActionResult> DeleteConfirmed(int id)
        {
            var place = await _repo.GetByIdAsync(id);
            if (place == null || !PlaceAccess.CanManage(place, User))
                return Unauthorized();

            await _repo.DeleteAsync(id);
            TempData["Success"] = "Đã xoá địa điểm thành công!";

            if (User.IsInRole("Admin"))
                return RedirectToAction("Index", "Place", new { area = "Admin" });

            return RedirectToAction(nameof(MyPlaces));
        }

        // ─────────────────────────────────────
        // Payment / Banner
        // ─────────────────────────────────────
        [Authorize(Roles = "Owner,Admin")]
        public async Task<IActionResult> Payment(int id)
        {
            var place = await _repo.GetByIdAsync(id);
            if (place == null || !PlaceAccess.CanManage(place, User))
                return Unauthorized();

            if (!BannerPaymentService.CanRequestBanner(place) && !User.IsInRole("Admin"))
            {
                TempData["Error"] = "Địa điểm này đang có banner hoặc yêu cầu banner chờ duyệt.";
                return RedirectToAction("Details", new { id });
            }

            return View(place);
        }

        [HttpPost]
        [Authorize(Roles = "Owner,Admin")]
        public async Task<IActionResult> UpdateBanner(int id,
            Microsoft.AspNetCore.Http.IFormFile bannerImage,
            Microsoft.AspNetCore.Http.IFormFile paymentProof)
        {
            var place = await _repo.GetByIdAsync(id);
            if (place == null || !PlaceAccess.CanManage(place, User))
                return Unauthorized();

            if (!BannerPaymentService.CanRequestBanner(place) && !User.IsInRole("Admin"))
            {
                TempData["Error"] = "Địa điểm này đang có banner hoặc yêu cầu banner chờ duyệt.";
                return RedirectToAction("Details", new { id });
            }

            // Kiểm tra cả 2 file trước khi lưu để không ghi banner khi thiếu biên lai
            if (await ImageUpload.ValidateAsync(bannerImage) is string bannerError)
            {
                TempData["Error"] = "Ảnh banner: " + bannerError;
                return RedirectToAction("Details", new { id });
            }
            if (await ImageUpload.ValidateAsync(paymentProof) is string proofError)
            {
                TempData["Error"] = "Ảnh biên lai chuyển khoản: " + proofError;
                return RedirectToAction("Details", new { id });
            }

            place.BannerUrl       = await ImageUpload.SaveAsync(bannerImage, "banners");
            place.PaymentProofUrl = await ImageUpload.SaveAsync(paymentProof, "payment");
            place.BannerStatus    = User.IsInRole("Admin") ? BannerStatus.Active : BannerStatus.PendingPayment;
            await _repo.UpdateAsync(place);
            TempData["Success"] = User.IsInRole("Admin")
                ? "Banner đã được kích hoạt!"
                : "Yêu cầu banner đã được gửi và đang chờ Admin xác nhận thanh toán.";

            return RedirectToAction("Details", new { id });
        }

        [HttpPost]
        [Authorize(Roles = "Owner,Admin")]
        public async Task<IActionResult> DeleteBanner(int id)
        {
            var place = await _repo.GetByIdAsync(id);
            if (place == null || !PlaceAccess.CanManage(place, User))
                return Unauthorized();

            place.BannerUrl       = null;
            place.PaymentProofUrl = null;
            place.BannerStatus    = BannerStatus.None;
            await _repo.UpdateAsync(place);
            TempData["Success"] = "Đã xóa banner quảng cáo!";

            return RedirectToAction("Details", new { id });
        }

        [HttpPost]
        [Authorize(Roles = "Owner,Admin")]
        public async Task<IActionResult> UploadBannerImage(int id, Microsoft.AspNetCore.Http.IFormFile bannerImage)
        {
            var place = await _repo.GetByIdAsync(id);
            if (place == null || !PlaceAccess.CanManage(place, User))
                return Unauthorized();

            if (place.BannerStatus != BannerStatus.Active && !User.IsInRole("Admin"))
            {
                TempData["Error"] = "Chiến dịch quảng cáo không hoạt động.";
                return RedirectToAction("Details", new { id });
            }

            if (await ImageUpload.ValidateAsync(bannerImage) is string bannerError)
            {
                TempData["Error"] = bannerError;
            }
            else
            {
                var oldBannerUrl = place.BannerUrl;
                place.BannerUrl = await ImageUpload.SaveAsync(bannerImage, "banners");
                // Ảnh mới của chủ quán phải được Admin duyệt lại trước khi hiện trên trang chủ
                bool isAdmin = User.IsInRole("Admin");
                if (!isAdmin) place.BannerStatus = BannerStatus.PendingPayment;
                await _repo.UpdateAsync(place);
                ImageUpload.TryDelete(oldBannerUrl);
                TempData["Success"] = isAdmin
                    ? "Đã cập nhật ảnh banner thành công!"
                    : "Đã tải ảnh banner mới, đang chờ Admin duyệt lại.";
            }

            return RedirectToAction("Details", new { id });
        }

        // ─────────────────────────────────────
        // Comments
        // ─────────────────────────────────────
        [HttpPost]
        [Authorize]
        public async Task<IActionResult> AddComment(int placeId, string content, int rating = 0)
        {
            if (string.IsNullOrWhiteSpace(content) || content.Length > PlaceReviewService.MaxCommentLength || rating is < 1 or > 5)
                return BadRequest();
            var place = await _repo.GetByIdAsync(placeId);
            if (place == null || !PlaceAccess.CanView(place, User)) return NotFound();

            await _reviews.AddCommentAsync(place, _userManager.GetUserId(User)!, content, rating);

            return RedirectToAction("Details", new { id = placeId });
        }

        // ─────────────────────────────────────
        // POST: /Place/VoteCommentHelpful
        // ─────────────────────────────────────
        [HttpPost]
        [Authorize]
        public async Task<IActionResult> VoteCommentHelpful(int commentId)
        {
            var userId = _userManager.GetUserId(User);
            if (userId == null)
                return Json(new { success = false, message = "Bạn cần đăng nhập để bình chọn." });

            var vote = await _reviews.VoteHelpfulAsync(commentId, userId, User);
            return vote.Status switch
            {
                HelpfulVoteStatus.NotFound => Json(new { success = false, message = "Không tìm thấy bình luận." }),
                HelpfulVoteStatus.AlreadyVoted => Json(new { success = false, alreadyVoted = true, message = "Bạn đã bình chọn bình luận này rồi." }),
                _ => Json(new { success = true, newCount = vote.HelpfulCount })
            };
        }

        // ─────────────────────────────────────
        // Images
        // ─────────────────────────────────────
        [HttpPost]
        [Authorize(Roles = "Owner,Admin")]
        public async Task<IActionResult> AddImage(int placeId, Microsoft.AspNetCore.Http.IFormFile image)
        {
            var place = await _repo.GetByIdAsync(placeId);
            if (place == null || !PlaceAccess.CanManage(place, User))
                return Unauthorized();

            if (await ImageUpload.ValidateAsync(image) is string imageError)
            {
                TempData["Error"] = imageError;
                return RedirectToAction("Details", new { id = placeId });
            }

            var img = new PlaceImage { PlaceId = placeId, ImageUrl = await ImageUpload.SaveAsync(image, "places") };
            _context.PlaceImages.Add(img);
            await _context.SaveChangesAsync();

            TempData["Success"] = "Đã thêm ảnh thành công!";
            return RedirectToAction("Details", new { id = placeId });
        }

        [HttpPost]
        [Authorize(Roles = "Owner,Admin")]
        public async Task<IActionResult> DeleteImage(int imageId, int placeId)
        {
            // Ảnh phải thuộc đúng placeId, nếu không chủ quán này xoá được ảnh của quán khác
            var img = await _context.PlaceImages.FirstOrDefaultAsync(i => i.Id == imageId && i.PlaceId == placeId);
            if (img == null) return NotFound();

            var place = await _repo.GetByIdAsync(placeId);
            if (place == null || !PlaceAccess.CanManage(place, User))
                return Unauthorized();

            _context.PlaceImages.Remove(img);
            await _context.SaveChangesAsync();
            ImageUpload.TryDelete(img.ImageUrl);

            TempData["Success"] = "Đã xóa ảnh!";
            return RedirectToAction("Details", new { id = placeId });
        }

        // ─────────────────────────────────────
        // VNPay – Khởi tạo thanh toán
        // ─────────────────────────────────────
        [HttpPost]
        [Authorize(Roles = "Owner,Admin")]
        public async Task<IActionResult> VnpayCheckout(int id, Microsoft.AspNetCore.Http.IFormFile bannerImage)
        {
            var place = await _repo.GetByIdAsync(id);
            if (place == null || !PlaceAccess.CanManage(place, User))
                return Unauthorized();

            if (!BannerPaymentService.CanRequestBanner(place))
            {
                TempData["Error"] = "Địa điểm này đang có banner hoặc yêu cầu banner chờ duyệt.";
                return RedirectToAction("Details", new { id });
            }

            if (await ImageUpload.ValidateAsync(bannerImage) is string bannerError)
            {
                TempData["Error"] = bannerError;
                return RedirectToAction("Payment", new { id });
            }

            // Ảnh chỉ được gắn vào Place sau khi thanh toán thành công
            var pendingBannerUrl = await ImageUpload.SaveAsync(bannerImage, "banners");
            var paymentUrl = await _bannerPayments.CreateCheckoutAsync(
                HttpContext, id, _userManager.GetUserId(User), pendingBannerUrl);
            return Redirect(paymentUrl);
        }

        // ─────────────────────────────────────
        // VNPay – Callback (Return URL, qua trình duyệt người dùng)
        // ─────────────────────────────────────
        public async Task<IActionResult> VnpayReturn()
        {
            var result = await _bannerPayments.ProcessCallbackAsync(Request.Query);

            switch (result.Outcome)
            {
                case BannerPaymentOutcome.InvalidSignature:
                    TempData["Error"] = "Chữ ký không hợp lệ. Vui lòng liên hệ hỗ trợ.";
                    return RedirectToAction("Index", "Home");

                case BannerPaymentOutcome.NotFound:
                    TempData["Error"] = "Không xác định được đơn hàng.";
                    return RedirectToAction("Index", "Home");

                case BannerPaymentOutcome.InvalidAmount:
                    TempData["Error"] = "Số tiền giao dịch không khớp. Vui lòng liên hệ hỗ trợ.";
                    return RedirectToAction("Details", new { id = result.PlaceId });

                case BannerPaymentOutcome.AlreadyProcessed:
                    // IPN có thể đã xử lý trước, nên vẫn báo đúng kết quả của giao dịch
                    if (result.Status == BannerPaymentStatus.Paid)
                        TempData["Success"] = "Giao dịch này đã được ghi nhận thành công trước đó.";
                    else
                        TempData["Error"] = "Giao dịch này đã thất bại hoặc đã bị hủy. Vui lòng tạo giao dịch mới.";
                    return RedirectToAction("Details", new { id = result.PlaceId });

                case BannerPaymentOutcome.Paid:
                    TempData["Success"] = $"Thanh toán VNPay thành công! Yêu cầu banner của {result.PlaceName} đang chờ Admin phê duyệt.";
                    return RedirectToAction("Details", new { id = result.PlaceId });

                case BannerPaymentOutcome.PaidNotApplied:
                    TempData["Error"] = "Đã nhận thanh toán nhưng địa điểm đang có banner khác. Vui lòng liên hệ Admin để được hỗ trợ.";
                    return RedirectToAction("Details", new { id = result.PlaceId });

                default:
                    // Thanh toán thất bại hoặc bị hủy
                    TempData["Error"] = result.ResponseCode switch
                    {
                        "24" => "Giao dịch bị hủy bởi người dùng.",
                        "11" => "Giao dịch hết hạn. Vui lòng thử lại.",
                        "09" => "Thẻ/tài khoản chưa đăng ký dịch vụ.",
                        _    => $"Thanh toán thất bại (Mã lỗi: {result.ResponseCode})."
                    };
                    return RedirectToAction("Payment", new { id = result.PlaceId });
            }
        }

        // ─────────────────────────────────────
        // VNPay – IPN (server VNPay gọi trực tiếp, không phụ thuộc trình duyệt người dùng)
        // ─────────────────────────────────────
        [HttpGet]
        public async Task<IActionResult> VnpayIpn()
        {
            var result = await _bannerPayments.ProcessCallbackAsync(Request.Query);

            var (rspCode, message) = result.Outcome switch
            {
                BannerPaymentOutcome.InvalidSignature => ("97", "Invalid signature"),
                BannerPaymentOutcome.NotFound => ("01", "Order not found"),
                BannerPaymentOutcome.InvalidAmount => ("04", "Invalid amount"),
                BannerPaymentOutcome.AlreadyProcessed => ("02", "Order already confirmed"),
                _ => ("00", "Confirm Success")
            };

            // VNPay yêu cầu đúng tên trường RspCode/Message nên không dùng camelCase mặc định
            return Json(new { RspCode = rspCode, Message = message }, new System.Text.Json.JsonSerializerOptions());
        }
    }
}
