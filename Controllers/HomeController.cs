using DACS.Models;
using DACS.Repositories;
using Microsoft.AspNetCore.Mvc;

namespace DACS.Controllers
{
    public class HomeController : Controller
    {
        private readonly IPlaceRepository _placeRepo;

        public HomeController(IPlaceRepository placeRepo)
        {
            _placeRepo = placeRepo;
        }

        public async Task<IActionResult> Index()
        {
            var model = new HomeIndexViewModel
            {
                // Danh sách đã cache (điểm, giá, loại Google, ảnh nhỏ) + trạng thái mở cửa tính theo giờ hiện tại
                Places = (await _placeRepo.GetApprovedListAsync()).Select(p => p.WithStatus(DateTime.UtcNow)).ToList()
            };
            return View(model);
        }

        /// <summary>Phòng chọn quán cho cả nhóm: /nhom tạo phòng, /nhom/ABC234 vào phòng (dữ liệu qua api/rooms).</summary>
        [Route("nhom/{code?}")]
        public IActionResult Room(string? code)
        {
            ViewBag.Code = code?.ToUpperInvariant();
            return View();
        }
    }
}
