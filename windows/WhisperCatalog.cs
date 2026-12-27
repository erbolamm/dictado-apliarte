using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;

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

    public static WhisperModelSpec? FindByPath(string? path)
    {
        if (string.IsNullOrWhiteSpace(path)) return null;
        var name = Path.GetFileName(path);
        return All.FirstOrDefault(m => string.Equals(m.Filename, name, StringComparison.OrdinalIgnoreCase));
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

    public WhisperPathResolver(
        string modelsDirectory,
        Func<string, string?>? getEnv = null,
        IEnumerable<string>? extraCliDirectories = null)
    {
        ModelsDirectory = modelsDirectory;
        this.getEnv = getEnv ?? Environment.GetEnvironmentVariable;
        this.extraCliDirectories = extraCliDirectories?.Where(d => !string.IsNullOrWhiteSpace(d)).ToArray() ?? [];
    }

    public static string DefaultModelsDirectory => Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
        "DictadoApliArte",
        "Models");

    public string ModelLocation(WhisperModelSpec spec) => Path.Combine(ModelsDirectory, spec.Filename);

    public bool IsInstalled(WhisperModelSpec spec)
    {
        var path = ModelLocation(spec);
        if (!IsMultilingualModelFile(path)) return false;
        try { return new FileInfo(path).Length == spec.SizeBytes; }
        catch (IOException) { return false; }
    }

    public HashSet<WhisperModelId> InstalledModels()
    {
        var set = new HashSet<WhisperModelId>();
        foreach (var spec in WhisperCatalog.All)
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

    public string? ResolveModel(string? configuredModel)
    {
        var envModel = getEnv("DICTADO_WHISPER_MODEL")?.Trim().Trim('"');
        if (!string.IsNullOrEmpty(envModel))
            return IsMultilingualModelFile(envModel) ? envModel : null;

        if (!string.IsNullOrWhiteSpace(configuredModel))
        {
            var trimmed = configuredModel.Trim().Trim('"');
            if (IsMultilingualModelFile(trimmed)) return trimmed;
        }

        foreach (var id in WhisperCatalog.DiscoveryOrder)
        {
            var candidate = ModelLocation(WhisperCatalog.Get(id));
            if (IsMultilingualModelFile(candidate)) return candidate;
        }
        return null;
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
