using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using Dictado;
using Xunit;

public class WhisperTests
{
    [Fact]
    public void CatalogMatchesUpstreamMacOsChecksumsAndSizes()
    {
        Assert.Equal(5, WhisperCatalog.All.Count);
        Assert.Equal("be07e048e1e599ad46341c8d2a135645097a538221678b7acdd1b1919c6e1b21", WhisperCatalog.Get(WhisperModelId.Tiny).Sha256);
        Assert.Equal(77_691_713L, WhisperCatalog.Get(WhisperModelId.Tiny).SizeBytes);
        Assert.Equal("60ed5bc3dd14eea856493d334349b405782ddcaf0028d4b5df4088345fba2efe", WhisperCatalog.Get(WhisperModelId.Base).Sha256);
        Assert.Equal("1be3a9b2063867b937e64e2ec7483364a79917e157fa98c5d94b5c1fffea987b", WhisperCatalog.Get(WhisperModelId.Small).Sha256);
        Assert.Equal("6c14d5adee5f86394037b4e4e8b59f1673b6cee10e3cf0b11bbdbee79c156208", WhisperCatalog.Get(WhisperModelId.Medium).Sha256);
        Assert.Equal("1fc70f774d38eb169993ac391eea357ef47c88757ef72ee5943879b7e8e2bc69", WhisperCatalog.Get(WhisperModelId.LargeV3Turbo).Sha256);
        Assert.All(WhisperCatalog.All, m => Assert.Equal("https", m.DownloadUri.Scheme));
    }

    [Theory]
    [InlineData(4, 8, WhisperModelId.Tiny)]
    [InlineData(6, 8, WhisperModelId.Base)]
    [InlineData(8, 8, WhisperModelId.Small)]
    [InlineData(16, 8, WhisperModelId.Medium)]
    [InlineData(24, 8, WhisperModelId.LargeV3Turbo)]
    [InlineData(32, 2, WhisperModelId.Base)]
    public void HardwareRecommendationRespectsRamAndCores(long ramGiB, int cores, WhisperModelId expected)
    {
        var hw = new HardwareProfile(ramGiB * WhisperCatalog.GiB, null, cores, 20L * WhisperCatalog.GiB);
        Assert.Equal(expected, hw.Recommend()?.Id);
    }

    [Fact]
    public void HardwareRecommendationRespectsDiskAndInstalledBypass()
    {
        var small = WhisperCatalog.Get(WhisperModelId.Small);
        var medium = WhisperCatalog.Get(WhisperModelId.Medium);

        var lowDisk = new HardwareProfile(32L * WhisperCatalog.GiB, null, 12, small.RequiredDiskBytes - 1);
        Assert.Equal(WhisperModelId.Base, lowDisk.Recommend()?.Id);
        Assert.Equal(WhisperModelId.Medium, lowDisk.Recommend(new HashSet<WhisperModelId> { medium.Id })?.Id);

        var unknownDisk = new HardwareProfile(32L * WhisperCatalog.GiB, null, 12, null);
        Assert.Null(unknownDisk.Recommend());

        var lowAvailRam = new HardwareProfile(32L * WhisperCatalog.GiB, 2L * WhisperCatalog.GiB, 12, 20L * WhisperCatalog.GiB);
        Assert.Equal(WhisperModelId.Tiny, lowAvailRam.Recommend()?.Id);
    }

    [Fact]
    public void PathResolverDiscoversModelsCliAndRejectsEnglishOnly()
    {
        var dir = Directory.CreateTempSubdirectory("WhisperPaths-");
        try
        {
            var modelsDir = Path.Combine(dir.FullName, "Models");
            Directory.CreateDirectory(modelsDir);
            var std = Path.Combine(modelsDir, "ggml-small.bin");
            var custom = Path.Combine(dir.FullName, "custom-multi.bin");
            var englishOnly = Path.Combine(dir.FullName, "ggml-small.en-q5_1.bin");
            var cli = Path.Combine(dir.FullName, "whisper-cli.exe");

            File.WriteAllBytes(std, [1, 2, 3]);
            File.WriteAllBytes(custom, [4, 5]);
            File.WriteAllBytes(englishOnly, [6, 7]);
            File.WriteAllBytes(cli, [0]);

            var env = new Dictionary<string, string?>();
            var resolver = new WhisperPathResolver(modelsDir, k => env.GetValueOrDefault(k), [dir.FullName]);

            Assert.Equal(std, resolver.ResolveModel(null));
            Assert.Equal(custom, resolver.ResolveModel(custom));
            Assert.Equal(cli, resolver.ResolveCli(null));
            Assert.False(WhisperPathResolver.IsMultilingualModelFile(englishOnly));

            env["DICTADO_WHISPER_MODEL"] = std;
            Assert.Equal(std, resolver.ResolveModel(custom));

            env["DICTADO_WHISPER_MODEL"] = Path.Combine(dir.FullName, "missing.bin");
            Assert.Null(resolver.ResolveModel(custom));
        }
        finally { dir.Delete(true); }
    }

    [Fact]
    public async Task DownloaderStreamsProgressVerifiesSha256AndPublishesAtomically()
    {
        var dir = Directory.CreateTempSubdirectory("WhisperDlOk-");
        try
        {
            byte[] payload = Enumerable.Range(0, 512 * 1024).Select(i => (byte)(i % 251)).ToArray();
            string sha = Convert.ToHexString(SHA256.HashData(payload)).ToLowerInvariant();
            var spec = MakeTestSpec("ggml-test.bin", payload.Length, sha);

            var events = new List<DownloadProgress>();
            var progress = new SyncProgress<DownloadProgress>(p => events.Add(p));

            using var handler = new StubHttpHandler(_ =>
            {
                var resp = new HttpResponseMessage(HttpStatusCode.OK)
                {
                    Content = new ByteArrayContent(payload),
                    RequestMessage = new HttpRequestMessage(HttpMethod.Get, spec.DownloadUri)
                };
                resp.Content.Headers.ContentLength = payload.Length;
                return resp;
            });

            using var downloader = new WhisperModelDownloader(dir.FullName, handler, _ => spec.RequiredDiskBytes + 1024);
            string finalPath = await downloader.DownloadAndVerifyAsync(spec, progress);

            Assert.Equal(Path.Combine(dir.FullName, spec.Filename), finalPath);
            Assert.True(File.Exists(finalPath));
            Assert.Equal(payload, await File.ReadAllBytesAsync(finalPath));
            Assert.Empty(Directory.GetFiles(dir.FullName, "*.partial"));

            Assert.Contains(events, e => e.Phase == DownloadPhase.Downloading);
            Assert.Contains(events, e => e.Phase == DownloadPhase.Verifying);
            Assert.Equal(DownloadPhase.Completed, events.Last().Phase);
            Assert.Equal(100, events.Last().Percentage, 3);
        }
        finally { dir.Delete(true); }
    }

    [Fact]
    public async Task DownloaderRejectsBadSha256AndCleansUpPartialFile()
    {
        var dir = Directory.CreateTempSubdirectory("WhisperDlBadSha-");
        try
        {
            byte[] payload = Encoding.UTF8.GetBytes("corrupted-whisper-bytes");
            var spec = MakeTestSpec("ggml-corrupt.bin", payload.Length, new string('0', 64));

            using var handler = new StubHttpHandler(_ =>
            {
                var resp = new HttpResponseMessage(HttpStatusCode.OK)
                {
                    Content = new ByteArrayContent(payload),
                    RequestMessage = new HttpRequestMessage(HttpMethod.Get, spec.DownloadUri)
                };
                resp.Content.Headers.ContentLength = payload.Length;
                return resp;
            });

            using var downloader = new WhisperModelDownloader(dir.FullName, handler, _ => spec.RequiredDiskBytes + 1024);
            var ex = await Assert.ThrowsAsync<ModelDownloadException>(() => downloader.DownloadAndVerifyAsync(spec));
            Assert.Equal(ModelDownloadFailure.ChecksumMismatch, ex.Failure);
            Assert.False(File.Exists(Path.Combine(dir.FullName, spec.Filename)));
            Assert.Empty(Directory.GetFiles(dir.FullName, "*.partial"));
        }
        finally { dir.Delete(true); }
    }

    [Fact]
    public async Task DownloaderRejectsInsufficientDiskOversizedStreamAndHttpErrors()
    {
        var dir = Directory.CreateTempSubdirectory("WhisperDlGuards-");
        try
        {
            byte[] payload = Encoding.UTF8.GetBytes("1234567890");
            string sha = Convert.ToHexString(SHA256.HashData(payload)).ToLowerInvariant();
            var spec = MakeTestSpec("ggml-guard.bin", payload.Length, sha);

            // Insufficient disk space
            using (var dl = new WhisperModelDownloader(dir.FullName, new StubHttpHandler(_ => throw new InvalidOperationException()), _ => spec.RequiredDiskBytes - 1))
            {
                var ex = await Assert.ThrowsAsync<ModelDownloadException>(() => dl.DownloadAndVerifyAsync(spec));
                Assert.Equal(ModelDownloadFailure.InsufficientDisk, ex.Failure);
            }

            // HTTP 503 response
            using (var dl = new WhisperModelDownloader(dir.FullName, new StubHttpHandler(_ => new HttpResponseMessage(HttpStatusCode.ServiceUnavailable)), _ => spec.RequiredDiskBytes + 1024))
            {
                var ex = await Assert.ThrowsAsync<ModelDownloadException>(() => dl.DownloadAndVerifyAsync(spec));
                Assert.Equal(ModelDownloadFailure.InvalidResponse, ex.Failure);
            }

            // Downgraded HTTP final URL
            using (var dl = new WhisperModelDownloader(dir.FullName, new StubHttpHandler(_ => new HttpResponseMessage(HttpStatusCode.OK)
            {
                Content = new ByteArrayContent(payload),
                RequestMessage = new HttpRequestMessage(HttpMethod.Get, "http://insecure.example/ggml-guard.bin")
            }), _ => spec.RequiredDiskBytes + 1024))
            {
                var ex = await Assert.ThrowsAsync<ModelDownloadException>(() => dl.DownloadAndVerifyAsync(spec));
                Assert.Equal(ModelDownloadFailure.InvalidResponse, ex.Failure);
            }

            // Oversized stream (no Content-Length header, extra bytes in body)
            using (var dl = new WhisperModelDownloader(dir.FullName, new StubHttpHandler(_ => new HttpResponseMessage(HttpStatusCode.OK)
            {
                Content = new StreamContent(new MemoryStream(Encoding.UTF8.GetBytes("1234567890EXTRA"))),
                RequestMessage = new HttpRequestMessage(HttpMethod.Get, spec.DownloadUri)
            }), _ => spec.RequiredDiskBytes + 1024))
            {
                var ex = await Assert.ThrowsAsync<ModelDownloadException>(() => dl.DownloadAndVerifyAsync(spec));
                Assert.Equal(ModelDownloadFailure.SizeMismatch, ex.Failure);
            }

            Assert.Empty(Directory.GetFiles(dir.FullName));
        }
        finally { dir.Delete(true); }
    }

    [Fact]
    public async Task DownloaderCleansUpOnCancellation()
    {
        var dir = Directory.CreateTempSubdirectory("WhisperDlCancel-");
        try
        {
            var spec = MakeTestSpec("ggml-cancel.bin", 1024, new string('a', 64));
            using var cts = new CancellationTokenSource();
            cts.Cancel();

            using var handler = new StubHttpHandler((_, ct) =>
            {
                ct.ThrowIfCancellationRequested();
                return new HttpResponseMessage(HttpStatusCode.OK);
            });

            using var dl = new WhisperModelDownloader(dir.FullName, handler, _ => spec.RequiredDiskBytes + 1024);
            await Assert.ThrowsAnyAsync<OperationCanceledException>(() => dl.DownloadAndVerifyAsync(spec, cancellationToken: cts.Token));
            Assert.Empty(Directory.GetFiles(dir.FullName));
        }
        finally { dir.Delete(true); }
    }

    static WhisperModelSpec MakeTestSpec(string filename, long size, string sha256) =>
        new(WhisperModelId.Tiny, "test", filename, size, sha256, 4L * WhisperCatalog.GiB, 512L * WhisperCatalog.MiB, 2);

    sealed class SyncProgress<T>(Action<T> onReport) : IProgress<T>
    {
        public void Report(T value) => onReport(value);
    }

    sealed class StubHttpHandler : HttpMessageHandler
    {
        readonly Func<HttpRequestMessage, CancellationToken, HttpResponseMessage> responder;
        public StubHttpHandler(Func<HttpRequestMessage, HttpResponseMessage> responder)
            => this.responder = (req, _) => responder(req);
        public StubHttpHandler(Func<HttpRequestMessage, CancellationToken, HttpResponseMessage> responder)
            => this.responder = responder;

        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
            => Task.FromResult(responder(request, cancellationToken));
    }
}
