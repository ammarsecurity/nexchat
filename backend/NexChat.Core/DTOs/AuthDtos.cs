namespace NexChat.Core.DTOs;

public record RegisterRequest(
    string Name,
    string Password,
    string Gender,
    string BirthDate,
    string? Country = null,
    string? CountryCode = null,
    string? PhoneNumber = null,
    string? OtpCode = null
);

public record LoginRequest(string Name, string Password);

public record CheckPhoneRequest(string? CountryCode, string? PhoneNumber);

public record AuthResponse(
    string Token,
    Guid UserId,
    string Name,
    string Gender,
    string UniqueCode,
    string? Avatar,
    bool IsFeatured = false,
    bool NeedsProfileContact = false
);

public record UserProfileDto(
    Guid Id,
    string Name,
    string Gender,
    string UniqueCode,
    bool IsOnline,
    string? Avatar,
    DateTime CreatedAt,
    bool IsFeatured = false,
    DateOnly? BirthDate = null,
    string? Country = null,
    string? PhoneNumber = null,
    bool ShowOnlineStatusToOthers = true,
    string? CoverImageUrl = null,
    IReadOnlyList<string>? ProfilePhotos = null,
    string? Bio = null,
    string DiscoverPreferGender = "all",
    int DiscoverAgeMin = 18,
    int DiscoverAgeMax = 60,
    bool DiscoverEnabled = false
);

public record UpdateBioRequest(string? Bio);

public record UpdateDiscoverOptInRequest(bool DiscoverEnabled);

public record UpdateDiscoverPrefsRequest(
    string? PreferGender = null,
    int? AgeMin = null,
    int? AgeMax = null
);

public record UpdateAvatarRequest(string? Avatar);

public record UpdateProfilePhotosRequest(IReadOnlyList<string>? Photos);

public record UpdateBirthDateRequest(string BirthDate);

public record UpdateProfileContactRequest(string Country, string CountryCode, string PhoneNumber);

public record UpdatePrivacyRequest(bool ShowOnlineStatusToOthers);

/// <summary>بروفايل عام لمستخدم آخر.</summary>
public record PublicProfileDto(
    Guid Id,
    string Name,
    string Gender,
    string UniqueCode,
    string? Avatar,
    bool IsFeatured = false,
    bool IsOnline = false,
    string? PhoneNumber = null,
    string? Country = null,
    bool IsContact = false,
    string? CoverImageUrl = null,
    IReadOnlyList<string>? ProfilePhotos = null,
    string? Bio = null
);

public record UpdateCoverRequest(string? CoverImageUrl);

public record DeleteAccountRequest(string Password);

public record AddSavedCodeRequest(string Code, string? Label);
