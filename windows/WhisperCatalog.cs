using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Threading;
using System.Threading.Tasks;

namespace Dictado;

public enum WhisperModelId
{
    Tiny,
    Base,
    Small,
    Medium,
    LargeV3Turbo
}

public sealed record WhisperModelSpec(
    WhisperModelId Id,
    string Slug,
    string Filename,
    long SizeBytes,
    string Sha256,
    long MinimumHostRamBytes,
    long EstimatedRamBytes,
    int MinimumCores)
{
    public const string BaseDownloadUrl = "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/";

    public Uri DownloadUri => new(BaseDownloadUrl + Filename);
    public long RequiredDiskBytes => SizeBytes * 2L + WhisperCatalog.DiskReserveBytes;

    public string HumanSize => SizeBytes >= WhisperCatalog.GiB
        ? $"{SizeBytes / (double)WhisperCatalog.GiB:0.00} GiB"
        : $"{SizeBytes / (double)WhisperCatalog.MiB:0} MB";
}

public static class WhisperCatalog
{
    public const long MiB = 1L << 20;
    public const long GiB = 1L << 30;
    public const long DiskReserveBytes = 512L * MiB;

    // Exact sizes and SHA-256 digests match upstream ggerganov/whisper.cpp Git LFS metadata
    // and macOS Sources/DictadoApliArte/WhisperModel.swift.
    public static readonly IReadOnlyList<WhisperModelSpec> All =
    [
        new(WhisperModelId.Tiny, "tiny", "ggml-tiny.bin",
            77_691_713L, "be07e048e1e599ad46341c8d2a135645097a538221678b7acdd1b1919c6e1b21",
            4L * GiB, 512L * MiB, 2),
        new(WhisperModelId.Base, "base", "ggml-base.bin",
            147_951_465L, "60ed5bc3dd14eea856493d334349b405782ddcaf0028d4b5df4088345fba2efe",
            6L * GiB, 768L * MiB, 2),
        new(WhisperModelId.Small, "small", "ggml-small.bin",
            487_601_967L, "1be3a9b2063867b937e64e2ec7483364a79917e157fa98c5d94b5c1fffea987b",
            8L * GiB, 1_536L * MiB, 4),
        new(WhisperModelId.Medium, "medium", "ggml-medium.bin",
            1_533_763_059L, "6c14d5adee5f86394037b4e4e8b59f1673b6cee10e3cf0b11bbdbee79c156208",
            16L * GiB, 4_096L * MiB, 6),
        new(WhisperModelId.LargeV3Turbo, "large-v3-turbo", "ggml-large-v3-turbo.bin",
            1_624_555_275L, "1fc70f774d38eb169993ac391eea357ef47c88757ef72ee5943879b7e8e2bc69",
            24L * GiB, 4_096L * MiB, 8),
    ];

    public static WhisperModelSpec Get(WhisperModelId id) => All.First(m => m.Id == id);

    public static WhisperModelSpec? FindBySlug(string? slug) =>
        All.FirstOrDefault(m => string.Equals(m.Slug, slug, StringComparison.OrdinalIgnoreCase));

    public static WhisperModelSpec? FindByPath(string? path, IReadOnlyList<WhisperModelSpec>? catalog = null)
    {
        if (string.IsNullOrWhiteSpace(path)) return null;
        var name = Path.GetFileName(path);
        var items = catalog ?? All;
        return items.FirstOrDefault(m => string.Equals(m.Filename, name, StringComparison.OrdinalIgnoreCase));
    }

    public static readonly WhisperModelId[] DiscoveryOrder =
    [
        WhisperModelId.Small,
        WhisperModelId.Base,
        WhisperModelId.Tiny,
        WhisperModelId.Medium,
        WhisperModelId.LargeV3Turbo
    ];
}

public sealed record ModelResolutionResult(string? ModelPath, bool CorruptedCatalogModel);

public sealed record WhisperTranscriptionOutcome(
    string? Transcript,
    bool MissingCliOrModel,
    bool CorruptedCatalogModel);

/// <summary>
/// Enforces the dictation stop invariant: close/stop microphone capture FIRST,
/// then run fail-closed SHA-256 model verification ONCE off the UI thread,
/// and only then invoke transcription.
/// </summary>
public static class WhisperTranscriptionCoordinator
{
    public static async Task<WhisperTranscriptionOutcome> StopVerifyAndTranscribeAsync(
        Action stopCapture,
        Func<string?> resolveCli,
        Func<ModelResolutionResult> verifyModelOnce,
        Func<string, string, Task<string>> transcribeAsync,
        CancellationToken cancellationToken = default)
    {
        stopCapture();
        cancellationToken.ThrowIfCancellationRequested();

        string? cliPath = resolveCli();
        var modelCheck = await Task.Run(verifyModelOnce, cancellationToken).ConfigureAwait(false);
        cancellationToken.ThrowIfCancellationRequested();

        if (cliPath == null || modelCheck.ModelPath == null)
        {
            return new WhisperTranscriptionOutcome(
                Transcript: null,
                MissingCliOrModel: !modelCheck.CorruptedCatalogModel,
                CorruptedCatalogModel: modelCheck.CorruptedCatalogModel);
        }

        string transcript = await transcribeAsync(cliPath, modelCheck.ModelPath).ConfigureAwait(false);
        return new WhisperTranscriptionOutcome(transcript, MissingCliOrModel: false, CorruptedCatalogModel: false);
    }
}

public sealed record HardwareProfile(
    long TotalRamBytes,
    long? AvailableRamBytes,
    int Cores,
    long? FreeDiskBytes)
{
    public long SafeRamBytes
    {
        get
        {
            double gib = TotalRamBytes / (double)WhisperCatalog.GiB;
            long reserve = gib switch
            {
                <= 4.5 => 5L * WhisperCatalog.GiB / 2,
                <= 8.5 => 7L * WhisperCatalog.GiB / 2,
                <= 16.5 => 5L * WhisperCatalog.GiB,
                <= 32.5 => 7L * WhisperCatalog.GiB,
                _ => 8L * WhisperCatalog.GiB
            };
            long totalBudget = TotalRamBytes - Math.Min(TotalRamBytes, reserve);
            if (AvailableRamBytes is not long available) return totalBudget;
            long availableBudget = available - Math.Min(available, 3L * WhisperCatalog.GiB / 2);
            return Math.Min(totalBudget, availableBudget);
        }
    }

    public WhisperModelSpec? Recommend(ISet<WhisperModelId>? installed = null)
    {
        for (int i = WhisperCatalog.All.Count - 1; i >= 0; i--)
        {
            var model = WhisperCatalog.All[i];
            bool hasModel = installed != null && installed.Contains(model.Id);
            if (SafeRamBytes >= model.EstimatedRamBytes
                && TotalRamBytes >= model.MinimumHostRamBytes
                && Cores >= model.MinimumCores
                && (hasModel || (FreeDiskBytes ?? 0) >= model.RequiredDiskBytes))
            {
                return model;
            }
        }
        return null;
    }

    public string FormatSummary()
    {
        double ramGiB = TotalRamBytes / (double)WhisperCatalog.GiB;
        string disk = FreeDiskBytes is long free
            ? $"{free / (double)WhisperCatalog.GiB:0.0} GiB libres"
            : "espacio libre desconocido";
        return $"{ramGiB:0} GiB de RAM · {Cores} núcleos · {disk}";
    }

    public static long? GetFreeDiskBytes(string directory)
    {
        try
        {
            var full = Path.GetFullPath(directory);
            var root = Path.GetPathRoot(full);
            if (string.IsNullOrEmpty(root)) return null;
            var drive = new DriveInfo(root);
            return drive.IsReady ? drive.AvailableFreeSpace : null;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or ArgumentException)
        {
            return null;
        }
    }
}

public sealed class WhisperPathResolver
{
    public string ModelsDirectory { get; }
    readonly Func<string, string?> getEnv;
    readonly IReadOnlyList<string> extraCliDirectories;
    readonly IReadOnlyList<WhisperModelSpec> catalog;

    public WhisperPathResolver(
        string modelsDirectory,
        Func<string, string?>? getEnv = null,
        IEnumerable<string>? extraCliDirectories = null,
        IReadOnlyList<WhisperModelSpec>? catalog = null)
    {
        ModelsDirectory = modelsDirectory;
        this.getEnv = getEnv ?? Environment.GetEnvironmentVariable;
        this.extraCliDirectories = extraCliDirectories?.Where(d => !string.IsNullOrWhiteSpace(d)).ToArray() ?? [];
        this.catalog = catalog ?? WhisperCatalog.All;
    }

    public static string DefaultModelsDirectory => Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
        "DictadoApliArte",
        "Models");

    public string ModelLocation(WhisperModelSpec spec) => Path.Combine(ModelsDirectory, spec.Filename);

    /// <summary>
    /// Fail-closed check: verifies a cached catalog model exists, matches exact size, and passes SHA-256.
    /// </summary>
    public bool IsInstalled(WhisperModelSpec spec)
    {
        var path = ModelLocation(spec);
        return VerifySpecFile(path, spec);
    }

    public HashSet<WhisperModelId> InstalledModels()
    {
        var set = new HashSet<WhisperModelId>();
        foreach (var spec in catalog)
            if (IsInstalled(spec)) set.Add(spec.Id);
        return set;
    }

    public string? ResolveCli(string? configuredCli)
    {
        var envCli = getEnv("DICTADO_WHISPER_CLI")?.Trim().Trim('"');
        if (!string.IsNullOrEmpty(envCli))
            return IsValidCliFile(envCli) ? envCli : null;

        if (!string.IsNullOrWhiteSpace(configuredCli) && IsValidCliFile(configuredCli.Trim().Trim('"')))
            return configuredCli.Trim().Trim('"');

        foreach (var dir in extraCliDirectories)
        {
            var candidate = Path.Combine(dir, "whisper-cli.exe");
            if (IsValidCliFile(candidate)) return candidate;
        }

        var pathEnv = getEnv("PATH") ?? "";
        foreach (var segment in pathEnv.Split(Path.PathSeparator, StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries))
        {
            try
            {
                var candidate = Path.Combine(segment.Trim('"'), "whisper-cli.exe");
                if (IsValidCliFile(candidate)) return candidate;
            }
            catch (ArgumentException) { }
        }
        return null;
    }

    /// <summary>
    /// Fast non-hashing check used at dictation start so microphone capture begins immediately.
    /// Does NOT replace fail-closed SHA-256 verification before transcription.
    /// </summary>
    public bool HasCandidateModel(string? configuredModel)
    {
        var envModel = getEnv("DICTADO_WHISPER_MODEL")?.Trim().Trim('"');
        if (!string.IsNullOrEmpty(envModel))
            return IsMultilingualModelFile(envModel);

        if (!string.IsNullOrWhiteSpace(configuredModel) && IsMultilingualModelFile(configuredModel.Trim().Trim('"')))
            return true;

        foreach (var id in WhisperCatalog.DiscoveryOrder)
        {
            var spec = catalog.FirstOrDefault(m => m.Id == id);
            if (spec != null && IsMultilingualModelFile(ModelLocation(spec)))
                return true;
        }
        return false;
    }

    /// <summary>
    /// Resolves a usable model path, enforcing fail-closed SHA-256 verification on any recognized catalog model.
    /// </summary>
    public string? ResolveModel(string? configuredModel) => ResolveModelWithDiagnostics(configuredModel).ModelPath;

    /// <summary>
    /// Resolves a verified model path and reports whether a recognized catalog model on disk failed integrity checks.
    /// </summary>
    public ModelResolutionResult ResolveModelWithDiagnostics(string? configuredModel)
    {
        bool sawCorruptedCatalog = false;

        var envModel = getEnv("DICTADO_WHISPER_MODEL")?.Trim().Trim('"');
        if (!string.IsNullOrEmpty(envModel))
        {
            if (VerifyModelFile(envModel, out bool corruptedEnv))
                return new ModelResolutionResult(envModel, false);
            return new ModelResolutionResult(null, corruptedEnv);
        }

        if (!string.IsNullOrWhiteSpace(configuredModel))
        {
            var trimmed = configuredModel.Trim().Trim('"');
            if (VerifyModelFile(trimmed, out bool corruptedConfigured))
                return new ModelResolutionResult(trimmed, false);
            if (corruptedConfigured)
                return new ModelResolutionResult(null, true);
        }

        foreach (var id in WhisperCatalog.DiscoveryOrder)
        {
            var spec = catalog.FirstOrDefault(m => m.Id == id);
            if (spec == null) continue;
            var candidate = ModelLocation(spec);
            if (!File.Exists(candidate)) continue;
            if (VerifySpecFile(candidate, spec))
                return new ModelResolutionResult(candidate, false);
            sawCorruptedCatalog = true;
        }

        return new ModelResolutionResult(null, sawCorruptedCatalog);
    }

    /// <summary>
    /// Fail-closed integrity check for a specific model path. Any file matching a catalog model filename
    /// MUST match exact expected byte size and SHA-256 digest before use.
    /// </summary>
    public bool VerifyModelFile(string path, out bool corruptedCatalogModel)
    {
        corruptedCatalogModel = false;
        if (!IsMultilingualModelFile(path))
        {
            if (!string.IsNullOrWhiteSpace(path) && File.Exists(path) && WhisperCatalog.FindByPath(path, catalog) != null)
                corruptedCatalogModel = true;
            return false;
        }

        var spec = WhisperCatalog.FindByPath(path, catalog);
        if (spec == null) return true;

        bool valid = VerifySpecFile(path, spec);
        if (!valid) corruptedCatalogModel = true;
        return valid;
    }

    public Task<bool> VerifyModelFileAsync(string path, CancellationToken cancellationToken = default) =>
        Task.Run(() =>
        {
            cancellationToken.ThrowIfCancellationRequested();
            return VerifyModelFile(path, out _);
        }, cancellationToken);

    public static bool VerifySpecFile(string path, WhisperModelSpec spec)
    {
        if (!IsMultilingualModelFile(path)) return false;
        try
        {
            var info = new FileInfo(path);
            if (!info.Exists || info.Length != spec.SizeBytes) return false;

            using var stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read, bufferSize: 1024 * 1024);
            byte[] hash = SHA256.HashData(stream);
            string actual = Convert.ToHexString(hash).ToLowerInvariant();
            return string.Equals(actual, spec.Sha256, StringComparison.OrdinalIgnoreCase);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            return false;
        }
    }

    public static bool IsValidCliFile(string path)
    {
        if (string.IsNullOrWhiteSpace(path) || !Path.IsPathFullyQualified(path)) return false;
        return Path.GetFileName(path).Equals("whisper-cli.exe", StringComparison.OrdinalIgnoreCase)
            && File.Exists(path);
    }

    public static bool IsMultilingualModelFile(string path)
    {
        if (string.IsNullOrWhiteSpace(path) || !Path.IsPathFullyQualified(path)) return false;
        if (!path.EndsWith(".bin", StringComparison.OrdinalIgnoreCase)) return false;
        var stem = Path.GetFileNameWithoutExtension(path);
        if (stem.Split('-').Any(part => part.EndsWith(".en", StringComparison.OrdinalIgnoreCase)))
            return false;
        try
        {
            var info = new FileInfo(path);
            return info.Exists && info.Length > 0;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            return false;
        }
    }
}
