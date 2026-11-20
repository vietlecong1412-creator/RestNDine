using System.Net;
using DACS.Repositories;
using Microsoft.AspNetCore.Mvc;

namespace DACS.Controllers
{
    /// <summary>
    /// Endpoint cho script chạy trên cùng máy (vd. import_full.py sau khi ghi thẳng vào DB).
    /// Chỉ nhận request từ localhost, không qua proxy.
    /// </summary>
    [ApiController]
    [Route("api/internal")]
    [ApiExplorerSettings(IgnoreApi = true)]
    public class InternalController : ControllerBase
    {
        private readonly IPlaceRepository _repo;

        public InternalController(IPlaceRepository repo)
        {
            _repo = repo;
        }

        private bool IsLocalRequest()
        {
            var remote = HttpContext.Connection.RemoteIpAddress;
            // Request qua reverse proxy (Render…) có X-Forwarded-For → không coi là local
            if (Request.Headers.ContainsKey("X-Forwarded-For")) return false;
            return remote != null && IPAddress.IsLoopback(remote);
        }

        // POST /api/internal/cache/clear
        [HttpPost("cache/clear")]
        public IActionResult ClearCache()
        {
            if (!IsLocalRequest()) return NotFound();
            _repo.InvalidatePlaceCaches();
            return Ok(new { success = true, clearedAt = DateTime.UtcNow });
        }
    }
}
