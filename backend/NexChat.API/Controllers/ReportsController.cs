using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.RateLimiting;
using Microsoft.EntityFrameworkCore;
using NexChat.Core.Entities;
using NexChat.Infrastructure.Data;
using System.Security.Claims;

namespace NexChat.API.Controllers;

/// <summary>
/// General user reporting (private chats, stories, profiles). Required by App Store
/// guideline 1.2: every place that shows user-generated content must offer a report action.
/// Reports land in the same queue the admin dashboard already reviews.
/// </summary>
[ApiController]
[Route("api/[controller]")]
[Authorize]
[EnableRateLimiting("api")]
public class ReportsController(AppDbContext db) : ControllerBase
{
    private Guid CurrentUserId =>
        Guid.Parse(User.FindFirstValue(ClaimTypes.NameIdentifier)!);

    public record CreateReportRequest(Guid TargetUserId, string? Reason, string? Source, string? Details);

    [HttpPost]
    public async Task<IActionResult> Create([FromBody] CreateReportRequest req)
    {
        if (req.TargetUserId == CurrentUserId)
            return BadRequest(new { message = "لا يمكن الإبلاغ عن نفسك" });

        var exists = await db.Users.AsNoTracking().AnyAsync(u => u.Id == req.TargetUserId);
        if (!exists)
            return NotFound(new { message = "المستخدم غير موجود" });

        var reason = (req.Reason ?? "").Trim();
        if (string.IsNullOrEmpty(reason)) reason = "other";
        var source = (req.Source ?? "").Trim();
        var details = (req.Details ?? "").Trim();

        var text = string.IsNullOrEmpty(source) ? reason : $"[{source}] {reason}";
        if (!string.IsNullOrEmpty(details)) text += $" — {details}";
        if (text.Length > 500) text = text[..500];

        var recent = DateTime.UtcNow.AddHours(-24);
        var already = await db.Reports.AnyAsync(r =>
            r.ReporterId == CurrentUserId &&
            r.ReportedId == req.TargetUserId &&
            r.Reason == text &&
            r.CreatedAt >= recent);
        if (already)
            return Ok(new { alreadyReported = true });

        db.Reports.Add(new Report
        {
            ReporterId = CurrentUserId,
            ReportedId = req.TargetUserId,
            Reason = text
        });
        await db.SaveChangesAsync();
        return Ok(new { alreadyReported = false });
    }
}
