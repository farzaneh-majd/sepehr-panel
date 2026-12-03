using System.Security.Claims;
using Microsoft.EntityFrameworkCore;
using SepehrPanel.Api.Data;
using SepehrPanel.Api.Models;

namespace SepehrPanel.Api.Endpoints;

public static class DocumentEndpoints
{
    private const long MaxUploadBytes = 20 * 1024 * 1024;
    private static readonly (string Name, string Key)[] DefaultFolders =
    [
        ("System", "system"),
        ("EPS", "eps"),
        ("C&DH", "cdh"),
        ("TTC & Communication", "ttc-communication"),
        ("Ground station", "ground-station"),
        ("Power and Electrical", "power-electrical"),
        ("ADCS", "adcs"),
        ("Payload", "payload"),
        ("Thermal", "thermal"),
        ("Structure", "structure")
    ];

    public static void MapDocuments(this RouteGroupBuilder api)
    {
        var documents = api.MapGroup("/documents").RequireAuthorization();

        documents.MapGet("/", async (int? folderId, string? scope, string? q, HttpContext http, AppDbContext db) =>
        {
            var userId = Api.UserId(http.User);
            if (!userId.HasValue) return Results.Unauthorized();
            await EnsureDefaultFolders(db, userId.Value);

            var allowed = await AccessibleFolderIds(db, http.User);
            if (folderId.HasValue && !allowed.Contains(folderId.Value)) return Results.Forbid();

            var query = (q ?? "").Trim();
            var normalizedScope = (scope ?? "folder").Trim().ToLowerInvariant();
            var folderQuery = db.DocumentFolders.AsNoTracking().Where(x => allowed.Contains(x.Id));
            var assetQuery = db.DocumentAssets.AsNoTracking().Where(x => allowed.Contains(x.FolderId));

            if (normalizedScope == "recent")
            {
                folderQuery = folderQuery.Where(_ => false);
                assetQuery = assetQuery.OrderByDescending(x => x.UpdatedAt).Take(100);
            }
            else if (normalizedScope == "starred")
            {
                folderQuery = folderQuery.Where(_ => false);
                assetQuery = assetQuery.Where(x => x.IsStarred).OrderByDescending(x => x.UpdatedAt);
            }
            else if (!string.IsNullOrWhiteSpace(query))
            {
                folderQuery = folderQuery.Where(x => x.Name.Contains(query));
                assetQuery = assetQuery.Where(x => x.Name.Contains(query) || (x.Description != null && x.Description.Contains(query)));
            }
            else
            {
                folderQuery = folderQuery.Where(x => x.ParentId == folderId);
                assetQuery = folderId.HasValue ? assetQuery.Where(x => x.FolderId == folderId.Value) : assetQuery.Where(_ => false);
            }

            var folders = await folderQuery.OrderBy(x => x.Name).Select(x => new
            {
                x.Id, x.Name, x.SystemKey, x.ParentId, x.AccessRole, x.CreatedAt, x.UpdatedAt,
                itemCount = db.DocumentFolders.Count(child => child.ParentId == x.Id) + db.DocumentAssets.Count(asset => asset.FolderId == x.Id)
            }).ToListAsync();

            var assets = await (from asset in assetQuery
                                join file in db.StoredFiles.AsNoTracking() on asset.FileId equals file.Id
                                join user in db.Users.AsNoTracking() on asset.UpdatedById equals user.Id
                                orderby asset.Name
                                select new
                                {
                                    asset.Id, asset.FolderId, asset.FileId, asset.Name, asset.Description, asset.IsStarred,
                                    file.Size, file.ContentType, asset.CreatedAt, asset.UpdatedAt,
                                    updatedBy = ((user.FirstName ?? "") + " " + (user.LastName ?? "")).Trim() == "" ? user.Username : ((user.FirstName ?? "") + " " + (user.LastName ?? "")).Trim()
                                }).ToListAsync();

            var breadcrumbs = folderId.HasValue ? await Breadcrumbs(db, folderId.Value, allowed) : [];
            return Results.Ok(Api.Ok(new { folders, documents = assets, breadcrumbs, currentFolderId = folderId, scope = normalizedScope }));
        });

        documents.MapPost("/folders", async (FolderWrite request, HttpContext http, AppDbContext db) =>
        {
            var userId = Api.UserId(http.User);
            if (!userId.HasValue) return Results.Unauthorized();
            var name = CleanName(request.Name, 160);
            if (name is null) return Results.BadRequest(new { message = "Folder name is required." });

            DocumentFolder? parent = null;
            if (request.ParentId.HasValue)
            {
                parent = await db.DocumentFolders.FindAsync(request.ParentId.Value);
                if (parent is null) return Results.NotFound(new { message = "Parent folder was not found." });
                if (!await CanAccessFolder(db, parent.Id, http.User)) return Results.Forbid();
            }
            else if (!http.User.IsInRole("admin")) return Results.Forbid();

            var duplicate = await db.DocumentFolders.AnyAsync(x => x.ParentId == request.ParentId && x.Name == name);
            if (duplicate) return Results.Conflict(new { message = "A folder with this name already exists here." });

            var role = http.User.IsInRole("admin") ? NormalizeRole(request.AccessRole) : parent!.AccessRole;
            var folder = new DocumentFolder
            {
                Name = name, ParentId = request.ParentId, AccessRole = role,
                SystemKey = parent?.SystemKey ?? Slug(request.SystemKey ?? name), CreatedById = userId.Value, UpdatedById = userId.Value
            };
            db.DocumentFolders.Add(folder);
            await db.SaveChangesAsync();
            return Results.Created($"/api/documents/folders/{folder.Id}", Api.Ok(folder));
        });

        documents.MapPut("/folders/{id:int}", async (int id, FolderWrite request, HttpContext http, AppDbContext db) =>
        {
            var folder = await db.DocumentFolders.FindAsync(id);
            var userId = Api.UserId(http.User);
            if (folder is null) return Results.NotFound();
            if (!userId.HasValue || !await CanAccessFolder(db, id, http.User)) return Results.Forbid();
            if (!folder.ParentId.HasValue && !http.User.IsInRole("admin")) return Results.Forbid();
            var name = CleanName(request.Name, 160);
            if (name is null) return Results.BadRequest(new { message = "Folder name is required." });
            if (await db.DocumentFolders.AnyAsync(x => x.Id != id && x.ParentId == folder.ParentId && x.Name == name))
                return Results.Conflict(new { message = "A folder with this name already exists here." });
            folder.Name = name;
            if (http.User.IsInRole("admin")) folder.AccessRole = NormalizeRole(request.AccessRole);
            folder.UpdatedById = userId.Value;
            await db.SaveChangesAsync();
            return Results.Ok(Api.Ok(folder));
        });

        documents.MapDelete("/folders/{id:int}", async (int id, HttpContext http, AppDbContext db) =>
        {
            var folder = await db.DocumentFolders.FindAsync(id);
            if (folder is null) return Results.NotFound();
            if (!await CanAccessFolder(db, id, http.User)) return Results.Forbid();
            if (!folder.ParentId.HasValue && !http.User.IsInRole("admin")) return Results.Forbid();
            if (await db.DocumentFolders.AnyAsync(x => x.ParentId == id) || await db.DocumentAssets.AnyAsync(x => x.FolderId == id))
                return Results.Conflict(new { message = "Move or delete this folder's contents first." });
            db.DocumentFolders.Remove(folder);
            await db.SaveChangesAsync();
            return Results.NoContent();
        });

        documents.MapPost("/folders/{folderId:int}/files", async (int folderId, HttpRequest request, HttpContext http, AppDbContext db) =>
        {
            var userId = Api.UserId(http.User);
            if (!userId.HasValue) return Results.Unauthorized();
            if (!await CanAccessFolder(db, folderId, http.User)) return Results.Forbid();
            var upload = await ReadUpload(request);
            if (upload.Error is not null) return Results.BadRequest(new { message = upload.Error });

            var file = new StoredFile { UserId = userId.Value, Name = upload.Name!, ContentType = upload.ContentType!, Size = upload.Data!.LongLength, Data = upload.Data };
            db.StoredFiles.Add(file);
            await db.SaveChangesAsync();
            var asset = new DocumentAsset { FolderId = folderId, FileId = file.Id, Name = file.Name, CreatedById = userId.Value, UpdatedById = userId.Value };
            db.DocumentAssets.Add(asset);
            await db.SaveChangesAsync();
            return Results.Created($"/api/documents/{asset.Id}", Api.Ok(await AssetDto(db, asset.Id)));
        }).DisableAntiforgery();

        documents.MapPut("/{id:int}", async (int id, DocumentWrite request, HttpContext http, AppDbContext db) =>
        {
            var asset = await db.DocumentAssets.FindAsync(id);
            var userId = Api.UserId(http.User);
            if (asset is null) return Results.NotFound();
            if (!userId.HasValue || !await CanAccessFolder(db, asset.FolderId, http.User)) return Results.Forbid();
            var name = CleanName(request.Name, 260);
            if (name is null) return Results.BadRequest(new { message = "Document name is required." });
            asset.Name = name; asset.Description = string.IsNullOrWhiteSpace(request.Description) ? null : request.Description.Trim(); asset.UpdatedById = userId.Value;
            await db.SaveChangesAsync();
            return Results.Ok(Api.Ok(await AssetDto(db, id)));
        });

        documents.MapPost("/{id:int}/star", async (int id, StarWrite request, HttpContext http, AppDbContext db) =>
        {
            var asset = await db.DocumentAssets.FindAsync(id);
            var userId = Api.UserId(http.User);
            if (asset is null) return Results.NotFound();
            if (!userId.HasValue || !await CanAccessFolder(db, asset.FolderId, http.User)) return Results.Forbid();
            asset.IsStarred = request.IsStarred; asset.UpdatedById = userId.Value;
            await db.SaveChangesAsync();
            return Results.Ok(Api.Ok(await AssetDto(db, id)));
        });

        documents.MapPost("/{id:int}/replace", async (int id, HttpRequest request, HttpContext http, AppDbContext db) =>
        {
            var asset = await db.DocumentAssets.FindAsync(id);
            var userId = Api.UserId(http.User);
            if (asset is null) return Results.NotFound();
            if (!userId.HasValue || !await CanAccessFolder(db, asset.FolderId, http.User)) return Results.Forbid();
            var upload = await ReadUpload(request);
            if (upload.Error is not null) return Results.BadRequest(new { message = upload.Error });
            var file = await db.StoredFiles.FindAsync(asset.FileId);
            if (file is null) return Results.NotFound();
            file.Name = upload.Name!; file.ContentType = upload.ContentType!; file.Size = upload.Data!.LongLength; file.Data = upload.Data; file.UserId = userId.Value;
            asset.Name = upload.Name!; asset.UpdatedById = userId.Value;
            await db.SaveChangesAsync();
            return Results.Ok(Api.Ok(await AssetDto(db, id)));
        }).DisableAntiforgery();

        documents.MapGet("/{id:int}/download", async (int id, HttpContext http, AppDbContext db) =>
        {
            var asset = await db.DocumentAssets.AsNoTracking().SingleOrDefaultAsync(x => x.Id == id);
            if (asset is null) return Results.NotFound();
            if (!await CanAccessFolder(db, asset.FolderId, http.User)) return Results.Forbid();
            var file = await db.StoredFiles.AsNoTracking().SingleOrDefaultAsync(x => x.Id == asset.FileId);
            return file is null ? Results.NotFound() : Results.File(file.Data, file.ContentType, asset.Name, enableRangeProcessing: true);
        });

        documents.MapDelete("/{id:int}", async (int id, HttpContext http, AppDbContext db) =>
        {
            var asset = await db.DocumentAssets.FindAsync(id);
            if (asset is null) return Results.NotFound();
            if (!await CanAccessFolder(db, asset.FolderId, http.User)) return Results.Forbid();
            var file = await db.StoredFiles.FindAsync(asset.FileId);
            db.DocumentAssets.Remove(asset);
            if (file is not null) db.StoredFiles.Remove(file);
            await db.SaveChangesAsync();
            return Results.NoContent();
        });
    }

    private static async Task EnsureDefaultFolders(AppDbContext db, int userId)
    {
        var roots = await db.DocumentFolders.Where(x => x.ParentId == null).ToListAsync();

        // Retire the original defaults only when they are empty. Existing user data is always preserved.
        var retiredKeys = new HashSet<string>(StringComparer.OrdinalIgnoreCase) { "general", "boards", "inventory" };
        foreach (var folder in roots.Where(x => retiredKeys.Contains(x.SystemKey)))
        {
            var hasContents = await db.DocumentFolders.AnyAsync(x => x.ParentId == folder.Id) ||
                              await db.DocumentAssets.AnyAsync(x => x.FolderId == folder.Id);
            if (!hasContents) db.DocumentFolders.Remove(folder);
        }

        var existingKeys = roots.Where(x => db.Entry(x).State != EntityState.Deleted).Select(x => x.SystemKey).ToHashSet(StringComparer.OrdinalIgnoreCase);
        foreach (var (name, key) in DefaultFolders.Where(x => !existingKeys.Contains(x.Key)))
            db.DocumentFolders.Add(new DocumentFolder { Name = name, SystemKey = key, AccessRole = "all", CreatedById = userId, UpdatedById = userId });

        await db.SaveChangesAsync();
    }

    private static async Task<HashSet<int>> AccessibleFolderIds(AppDbContext db, ClaimsPrincipal user)
    {
        var folders = await db.DocumentFolders.AsNoTracking().Select(x => new { x.Id, x.ParentId, x.AccessRole }).ToListAsync();
        if (user.IsInRole("admin")) return folders.Select(x => x.Id).ToHashSet();
        var role = user.FindFirstValue(ClaimTypes.Role) ?? "user";
        var byId = folders.ToDictionary(x => x.Id);
        bool Allowed(int id)
        {
            var seen = new HashSet<int>();
            while (byId.TryGetValue(id, out var current) && seen.Add(id))
            {
                if (current.AccessRole != "all" && !string.Equals(current.AccessRole, role, StringComparison.OrdinalIgnoreCase)) return false;
                if (!current.ParentId.HasValue) return true;
                id = current.ParentId.Value;
            }
            return false;
        }
        return folders.Where(x => Allowed(x.Id)).Select(x => x.Id).ToHashSet();
    }

    internal static async Task<bool> CanAccessFolder(AppDbContext db, int id, ClaimsPrincipal user) => (await AccessibleFolderIds(db, user)).Contains(id);

    private static async Task<List<object>> Breadcrumbs(AppDbContext db, int id, HashSet<int> allowed)
    {
        var result = new List<object>();
        var seen = new HashSet<int>();
        while (allowed.Contains(id) && seen.Add(id))
        {
            var folder = await db.DocumentFolders.AsNoTracking().SingleOrDefaultAsync(x => x.Id == id);
            if (folder is null) break;
            result.Add(new { folder.Id, folder.Name });
            if (!folder.ParentId.HasValue) break;
            id = folder.ParentId.Value;
        }
        result.Reverse();
        return result;
    }

    private static async Task<object?> AssetDto(AppDbContext db, int id) => await (from asset in db.DocumentAssets.AsNoTracking()
        join file in db.StoredFiles.AsNoTracking() on asset.FileId equals file.Id
        join user in db.Users.AsNoTracking() on asset.UpdatedById equals user.Id
        where asset.Id == id
        select new { asset.Id, asset.FolderId, asset.FileId, asset.Name, asset.Description, asset.IsStarred, file.Size, file.ContentType, asset.CreatedAt, asset.UpdatedAt, updatedBy = ((user.FirstName ?? "") + " " + (user.LastName ?? "")).Trim() == "" ? user.Username : ((user.FirstName ?? "") + " " + (user.LastName ?? "")).Trim() }).SingleOrDefaultAsync();

    private static async Task<(string? Name, string? ContentType, byte[]? Data, string? Error)> ReadUpload(HttpRequest request)
    {
        if (!request.HasFormContentType) return (null, null, null, "A file upload is required.");
        var form = await request.ReadFormAsync();
        var upload = form.Files.GetFile("file");
        if (upload is null || upload.Length == 0) return (null, null, null, "Choose a non-empty file.");
        if (upload.Length > MaxUploadBytes) return (null, null, null, "Files may not exceed 20 MB.");
        var name = CleanName(Path.GetFileName(upload.FileName), 260);
        if (name is null) return (null, null, null, "The file name is invalid.");
        await using var stream = new MemoryStream();
        await upload.CopyToAsync(stream);
        return (name, string.IsNullOrWhiteSpace(upload.ContentType) ? "application/octet-stream" : upload.ContentType, stream.ToArray(), null);
    }

    private static string NormalizeRole(string? role) => role?.Trim().ToLowerInvariant() is "admin" or "user" ? role.Trim().ToLowerInvariant() : "all";
    private static string? CleanName(string? value, int max) { var clean = value?.Trim(); return string.IsNullOrWhiteSpace(clean) ? null : clean[..Math.Min(clean.Length, max)]; }
    private static string Slug(string value) { var clean = new string(value.Trim().ToLowerInvariant().Select(c => char.IsLetterOrDigit(c) ? c : '-').ToArray()).Trim('-'); return string.IsNullOrWhiteSpace(clean) ? "section" : clean[..Math.Min(clean.Length, 80)]; }
}

public sealed record FolderWrite(string Name, int? ParentId, string? AccessRole, string? SystemKey);
public sealed record DocumentWrite(string Name, string? Description);
public sealed record StarWrite(bool IsStarred);
