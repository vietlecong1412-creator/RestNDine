using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Identity;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;
using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading.Tasks;
using DACS.Areas.Admin.Models;
using DACS.Data;
using DACS.Repositories;

namespace DACS.Areas.Admin.Controllers
{
    [Area("Admin")]
    [Authorize(Roles = "Admin")]
    public class UserController : Controller
    {
        private readonly UserManager<IdentityUser> _userManager;
        private readonly RoleManager<IdentityRole> _roleManager;
        private readonly ApplicationDbContext _context;
        private readonly IPlaceRepository _placeRepository;

        public UserController(
            UserManager<IdentityUser> userManager, 
            RoleManager<IdentityRole> roleManager,
            ApplicationDbContext context,
            IPlaceRepository placeRepository)
        {
            _userManager = userManager;
            _roleManager = roleManager;
            _context = context;
            _placeRepository = placeRepository;
        }

        private const int UsersPageSize = 50;
        private const string FakeEmailSuffix = "@restndine.test";

        // Một truy vấn duy nhất (không gọi GetRolesAsync cho từng tài khoản), có phân trang.
        // Tài khoản giả của người viết bình luận Google (@restndine.test) mặc định bị ẩn.
        public async Task<IActionResult> Index(string searchTerm = null, string roleFilter = null, bool showFake = false, int page = 1)
        {
            var query =
                from u in _context.Users.AsNoTracking()
                select new
                {
                    u.Id,
                    u.Email,
                    u.UserName,
                    u.EmailConfirmed,
                    u.LockoutEnd,
                    Role = (from ur in _context.UserRoles
                            join r in _context.Roles on ur.RoleId equals r.Id
                            where ur.UserId == u.Id
                            select r.Name).FirstOrDefault() ?? "Customer"
                };

            if (!showFake)
                query = query.Where(u => u.Email == null || !u.Email.EndsWith(FakeEmailSuffix));
            if (!string.IsNullOrWhiteSpace(searchTerm))
            {
                var term = searchTerm.Trim();
                query = query.Where(u => (u.Email != null && u.Email.Contains(term)) || (u.UserName != null && u.UserName.Contains(term)));
            }
            if (!string.IsNullOrEmpty(roleFilter))
                query = query.Where(u => u.Role == roleFilter);

            var total = await query.CountAsync();
            var totalPages = Math.Max(1, (int)Math.Ceiling(total / (double)UsersPageSize));
            page = Math.Clamp(page, 1, totalPages);

            var now = DateTimeOffset.UtcNow;
            var list = (await query
                    .OrderBy(u => u.Email)
                    .Skip((page - 1) * UsersPageSize)
                    .Take(UsersPageSize)
                    .ToListAsync())
                .Select(u => new UserListViewModel
                {
                    Id = u.Id,
                    Email = u.Email,
                    Role = u.Role,
                    IsLockedOut = u.LockoutEnd.HasValue && u.LockoutEnd.Value > now,
                    EmailConfirmed = u.EmailConfirmed,
                    LockoutEnd = u.LockoutEnd
                })
                .ToList();

            ViewBag.SearchTerm = searchTerm;
            ViewBag.RoleFilter = roleFilter;
            ViewBag.ShowFake = showFake;
            ViewBag.Page = page;
            ViewBag.TotalPages = totalPages;
            ViewBag.Total = total;

            return View(list);
        }

        [HttpPost]
        public async Task<IActionResult> ChangeRole(string userId, string newRole)
        {
            var user = await _userManager.FindByIdAsync(userId);
            if (user == null) return NotFound();

            // Ngăn Admin tự tước quyền Admin của chính mình
            var currentUser = await _userManager.GetUserAsync(User);
            if (currentUser != null && currentUser.Id == userId && newRole != "Admin")
            {
                TempData["Error"] = "Bạn không thể tự tước quyền Admin của chính mình!";
                return RedirectToAction(nameof(Index));
            }

            var currentRoles = await _userManager.GetRolesAsync(user);
            await _userManager.RemoveFromRolesAsync(user, currentRoles);
            
            if (newRole == "Admin" || newRole == "Owner" || newRole == "Customer")
            {
                await _userManager.AddToRoleAsync(user, newRole);
                TempData["Success"] = $"Đã cập nhật quyền thành công cho {user.Email} thành {newRole}!";
            }

            return RedirectToAction(nameof(Index));
        }

        [HttpPost]
        public async Task<IActionResult> ToggleLockout(string userId)
        {
            var user = await _userManager.FindByIdAsync(userId);
            if (user == null) return NotFound();

            // Ngăn Admin tự khóa tài khoản của chính mình
            var currentUser = await _userManager.GetUserAsync(User);
            if (currentUser != null && currentUser.Id == userId)
            {
                TempData["Error"] = "Bạn không thể tự khóa tài khoản của chính mình!";
                return RedirectToAction(nameof(Index));
            }

            var isLocked = await _userManager.IsLockedOutAsync(user);
            if (isLocked)
            {
                // Mở khóa
                await _userManager.SetLockoutEndDateAsync(user, null);
                TempData["Success"] = $"Đã mở khóa tài khoản cho {user.Email}!";
            }
            else
            {
                // Khóa tài khoản
                await _userManager.SetLockoutEndDateAsync(user, DateTimeOffset.UtcNow.AddYears(100));
                TempData["Success"] = $"Đã khóa tài khoản thành công cho {user.Email}!";
            }

            return RedirectToAction(nameof(Index));
        }

        [HttpPost]
        public async Task<IActionResult> DeleteUser(string userId)
        {
            var user = await _userManager.FindByIdAsync(userId);
            if (user == null) return NotFound();

            // Ngăn Admin tự xóa tài khoản của chính mình
            var currentUser = await _userManager.GetUserAsync(User);
            if (currentUser != null && currentUser.Id == userId)
            {
                TempData["Error"] = "Bạn không thể tự xóa tài khoản của chính mình!";
                return RedirectToAction(nameof(Index));
            }

            try
            {
                // Xóa toàn bộ ĐỊA ĐIỂM sở hữu bởi người dùng này
                // (Các hình ảnh PlaceImages và bình luận PlaceComments thuộc địa điểm sẽ tự động xóa Cascade nhờ ràng buộc khóa ngoại ở DB)
                var ownedPlaces = _context.Places.Where(p => p.OwnerId == userId);
                _context.Places.RemoveRange(ownedPlaces);

                // Áp dụng các thay đổi xóa địa điểm sở hữu trước
                await _context.SaveChangesAsync();
                _placeRepository.InvalidatePlaceCaches();

                // Phiếu "Hữu ích" của người này: trên SQL Server không xóa dây chuyền theo user được
                // (bảng phiếu đã bị xóa dây chuyền theo bình luận), nên xóa trước cho mọi hệ quản trị
                await _context.CommentHelpfulVotes.Where(v => v.UserId == userId).ExecuteDeleteAsync();

                // 3. Tiến hành xóa tài khoản người dùng
                // (Toàn bộ bình luận do người dùng này viết tại các địa điểm khác cũng tự động được DB xóa Cascade nhờ ràng buộc khóa ngoại UserId)
                var result = await _userManager.DeleteAsync(user);
                if (result.Succeeded)
                {
                    TempData["Success"] = $"Đã xóa tài khoản {user.Email} khỏi hệ thống thành công!";
                }
                else
                {
                    TempData["Error"] = "Đã xảy ra lỗi khi xóa tài khoản từ hệ thống Identity.";
                }
            }
            catch (Exception ex)
            {
                TempData["Error"] = $"Lỗi hệ thống cơ sở dữ liệu: {ex.Message}";
            }

            return RedirectToAction(nameof(Index));
        }
    }
}
