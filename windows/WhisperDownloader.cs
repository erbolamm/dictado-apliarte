using System;
using System.IO;
using System.Net;
using System.Net.Http;
using System.Security.Cryptography;
using System.Threading;
using System.Threading.Tasks;

namespace Dictado;

public enum DownloadPhase
{
    Downloading,
    Verifying,
    Completed
}

public sealed record DownloadProgress(
    WhisperModelSpec Model,
    DownloadPhase Phase,
    long BytesProcessed,
    long TotalBytes)
{
    public double Percentage => TotalBytes > 0
        ? Math.Clamp(BytesProcessed * 100.0 / TotalBytes, 0, 100)
        : 0;

    public string FormatStatus() => Phase switch
    {
        DownloadPhase.Downloading =>
            $"Descargando {Model.Slug}: {Percentage:0}% ({BytesProcessed / (double)WhisperCatalog.MiB:0.0} / {TotalBytes / (double)WhisperCatalog.MiB:0.0} MB)",
        DownloadPhase.Verifying =>
            $"Verificando SHA-256 de {Model.Slug}: {Percentage:0}%…",
        DownloadPhase.Completed =>
            $"Modelo {Model.Slug} verificado y listo",
        _ => ""
    };
}

public enum ModelDownloadFailure
{
    InsufficientDisk,
    InvalidResponse,
    SizeMismatch,
    ChecksumMismatch,
    Timeout
}

public sealed class ModelDownloadException : Exception
{
    public ModelDownloadFailure Failure { get; }

    public ModelDownloadException(ModelDownloadFailure failure, string message) : base(message)
    {
        Failure = failure;
    }
}

public sealed class WhisperModelDownloader : IDisposable
{
    public static readonly TimeSpan DefaultIdleReadTimeout = TimeSpan.FromSeconds(30);

    readonly string modelsDirectory;
    readonly HttpClient client;
    readonly Func<string, long?> freeDiskProvider;
    readonly TimeSpan idleReadTimeout;
    readonly bool ownsClient;

    public WhisperModelDownloader(
        string modelsDirectory,
        HttpMessageHandler? handler = null,
        Func<string, long?>? freeDiskProvider = null,
        TimeSpan? idleReadTimeout = null)
    {
        this.modelsDirectory = modelsDirectory;
        this.freeDiskProvider = freeDiskProvider ?? HardwareProfile.GetFreeDiskBytes;
        this.idleReadTimeout = idleReadTimeout ?? DefaultIdleReadTimeout;
        if (handler != null)
        {
            client = new HttpClient(handler, disposeHandler: false) { Timeout = Timeout.InfiniteTimeSpan };
            ownsClient = true;
        }
        else
        {
            client = new HttpClient(new HttpClientHandler
            {
                AllowAutoRedirect = true,
                MaxAutomaticRedirections = 5
            })
            {
                Timeout = Timeout.InfiniteTimeSpan
            };
            ownsClient = true;
        }
    }

    /// <summary>
    /// Removes orphaned temporary .partial files left behind by interrupted/crashed downloads.
    /// </summary>
    public static int CleanupStalePartials(string modelsDirectory)
    {
        int removed = 0;
        if (string.IsNullOrWhiteSpace(modelsDirectory) || !Directory.Exists(modelsDirectory))
            return 0;

        try
        {
            foreach (var file in Directory.EnumerateFiles(modelsDirectory, "*.partial", SearchOption.TopDirectoryOnly))
            {
                var name = Path.GetFileName(file);
                if (!name.StartsWith('.')) continue;
                try
                {
                    File.Delete(file);
                    removed++;
                }
                catch (IOException) { }
                catch (UnauthorizedAccessException) { }
            }
        }
        catch (IOException) { }
        catch (UnauthorizedAccessException) { }

        return removed;
    }

    public async Task<string> DownloadAndVerifyAsync(
        WhisperModelSpec spec,
        IProgress<DownloadProgress>? progress = null,
        CancellationToken cancellationToken = default)
    {
        Directory.CreateDirectory(modelsDirectory);
        CleanupStalePartials(modelsDirectory);

        long? freeBytes = freeDiskProvider(modelsDirectory);
        if (freeBytes is null || freeBytes < spec.RequiredDiskBytes)
        {
            throw new ModelDownloadException(
                ModelDownloadFailure.InsufficientDisk,
                "No hay espacio libre suficiente para descargar y verificar este modelo.");
        }

        if (!string.Equals(spec.DownloadUri.Scheme, Uri.UriSchemeHttps, StringComparison.OrdinalIgnoreCase))
        {
            throw new ModelDownloadException(
                ModelDownloadFailure.InvalidResponse,
                "Solo se permiten descargas HTTPS para modelos Whisper.");
        }

        string stagedPath = Path.Combine(modelsDirectory, $".{spec.Filename}.{Guid.NewGuid():N}.partial");
        string finalPath = Path.Combine(modelsDirectory, spec.Filename);

        try
        {
            using var request = new HttpRequestMessage(HttpMethod.Get, spec.DownloadUri);
            using var headerTimeout = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
            headerTimeout.CancelAfter(idleReadTimeout);

            HttpResponseMessage response;
            try
            {
                response = await client.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, headerTimeout.Token).ConfigureAwait(false);
            }
            catch (OperationCanceledException) when (!cancellationToken.IsCancellationRequested)
            {
                throw new ModelDownloadException(
                    ModelDownloadFailure.Timeout,
                    "El servidor tardó demasiado en responder al iniciar la descarga.");
            }

            using (response)
            {
                var finalUri = response.RequestMessage?.RequestUri ?? spec.DownloadUri;
                if (response.StatusCode != HttpStatusCode.OK
                    || !string.Equals(finalUri.Scheme, Uri.UriSchemeHttps, StringComparison.OrdinalIgnoreCase))
                {
                    throw new ModelDownloadException(
                        ModelDownloadFailure.InvalidResponse,
                        $"El servidor no entregó el modelo (HTTP {(int)response.StatusCode}).");
                }

                if (response.Content.Headers.ContentLength is long headerLength && headerLength != spec.SizeBytes)
                {
                    throw new ModelDownloadException(
                        ModelDownloadFailure.SizeMismatch,
                        "El tamaño anunciado por el servidor no coincide con el modelo esperado.");
                }

                long totalReceived = 0;
                progress?.Report(new DownloadProgress(spec, DownloadPhase.Downloading, 0, spec.SizeBytes));

                await using (var network = await response.Content.ReadAsStreamAsync(headerTimeout.Token).ConfigureAwait(false))
                await using (var file = new FileStream(
                    stagedPath,
                    FileMode.CreateNew,
                    FileAccess.Write,
                    FileShare.None,
                    bufferSize: 128 * 1024,
                    useAsync: true))
                {
                    byte[] buffer = new byte[128 * 1024];
                    long lastReported = 0;
                    while (true)
                    {
                        int read;
                        using var readTimeout = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
                        readTimeout.CancelAfter(idleReadTimeout);
                        try
                        {
                            read = await network.ReadAsync(buffer, readTimeout.Token).ConfigureAwait(false);
                        }
                        catch (OperationCanceledException) when (!cancellationToken.IsCancellationRequested)
                        {
                            throw new ModelDownloadException(
                                ModelDownloadFailure.Timeout,
                                "La descarga se detuvo por inactividad de red. Inténtalo de nuevo.");
                        }

                        if (read <= 0) break;

                        totalReceived += read;
                        if (totalReceived > spec.SizeBytes)
                        {
                            throw new ModelDownloadException(
                                ModelDownloadFailure.SizeMismatch,
                                "El archivo descargado excede el tamaño esperado del modelo.");
                        }
                        await file.WriteAsync(buffer.AsMemory(0, read), cancellationToken).ConfigureAwait(false);

                        if (totalReceived - lastReported >= 256 * 1024 || totalReceived == spec.SizeBytes)
                        {
                            lastReported = totalReceived;
                            progress?.Report(new DownloadProgress(spec, DownloadPhase.Downloading, totalReceived, spec.SizeBytes));
                        }
                    }
                    await file.FlushAsync(cancellationToken).ConfigureAwait(false);
                }

                if (totalReceived != spec.SizeBytes)
                {
                    throw new ModelDownloadException(
                        ModelDownloadFailure.SizeMismatch,
                        "La descarga quedó incompleta y no coincide con el tamaño esperado.");
                }
            }

            await VerifyFileAsync(stagedPath, spec, progress, cancellationToken).ConfigureAwait(false);
            cancellationToken.ThrowIfCancellationRequested();

            File.Move(stagedPath, finalPath, overwrite: true);
            progress?.Report(new DownloadProgress(spec, DownloadPhase.Completed, spec.SizeBytes, spec.SizeBytes));
            return finalPath;
        }
        catch
        {
            TryDelete(stagedPath);
            throw;
        }
    }

    public static async Task VerifyFileAsync(
        string filePath,
        WhisperModelSpec spec,
        IProgress<DownloadProgress>? progress = null,
        CancellationToken cancellationToken = default)
    {
        var info = new FileInfo(filePath);
        if (!info.Exists || info.Length != spec.SizeBytes)
        {
            throw new ModelDownloadException(
                ModelDownloadFailure.SizeMismatch,
                "El tamaño del archivo del modelo no coincide con el esperado.");
        }

        using var hasher = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
        await using var stream = new FileStream(
            filePath,
            FileMode.Open,
            FileAccess.Read,
            FileShare.Read,
            bufferSize: 1024 * 1024,
            useAsync: true);

        byte[] buffer = new byte[1024 * 1024];
        long hashed = 0;
        long lastReported = 0;
        progress?.Report(new DownloadProgress(spec, DownloadPhase.Verifying, 0, spec.SizeBytes));

        int read;
        while ((read = await stream.ReadAsync(buffer, cancellationToken).ConfigureAwait(false)) > 0)
        {
            hasher.AppendData(buffer, 0, read);
            hashed += read;
            if (hashed - lastReported >= 4L * WhisperCatalog.MiB || hashed == spec.SizeBytes)
            {
                lastReported = hashed;
                progress?.Report(new DownloadProgress(spec, DownloadPhase.Verifying, hashed, spec.SizeBytes));
            }
        }

        string actualHash = Convert.ToHexString(hasher.GetHashAndReset()).ToLowerInvariant();
        if (!string.Equals(actualHash, spec.Sha256, StringComparison.OrdinalIgnoreCase))
        {
            throw new ModelDownloadException(
                ModelDownloadFailure.ChecksumMismatch,
                "La suma de comprobación SHA-256 del modelo no coincide. Archivo descartado.");
        }
    }

    static void TryDelete(string path)
    {
        try { if (File.Exists(path)) File.Delete(path); }
        catch (IOException) { }
        catch (UnauthorizedAccessException) { }
    }

    public void Dispose()
    {
        if (ownsClient) client.Dispose();
    }
}
