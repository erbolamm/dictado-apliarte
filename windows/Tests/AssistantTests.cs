using System;
using System.Collections.Generic;
using System.Net;
using System.Net.Http;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using Dictado;
using Xunit;

public class AssistantTests
{
    [Theory]
    [InlineData("http://127.0.0.1:8791/api/chat?agent=asistente-windows")]
    [InlineData("https://localhost:9443/receive?source=windows")]
    [InlineData("http://[::1]:8791/api/chat?agent=asistente-windows")]
    public void AcceptsValidLoopbackEndpoints(string endpoint)
    {
        var uri = AssistantNotifier.ValidateLocalEndpoint(endpoint);
        Assert.NotNull(uri);
    }

    [Theory]
    [InlineData("")]
    [InlineData("https://example.test/receive")]
    [InlineData("http://localhost.example.test/receive")]
    [InlineData("http://user@localhost:8791/api/chat")]
    [InlineData("http://127.0.0.1:8791/api/chat#fragment")]
    [InlineData("file:///C:/temp/notify")]
    [InlineData("localhost:8791/api/chat")]
    public void RejectsNonLoopbackOrUnsafeEndpoints(string endpoint)
    {
        Assert.Null(AssistantNotifier.ValidateLocalEndpoint(endpoint));
    }

    [Fact]
    public void FreshPreferencesDefaultOffAndRespectEnvOverride()
    {
        var options = new Preferences();
        Assert.Null(AssistantNotifier.ResolveConfiguredEndpoint(options, _ => null));

        // Disabled opt-in must NOT be bypassed by DICTADO_ALERT_URL.
        Assert.Null(AssistantNotifier.ResolveConfiguredEndpoint(options, k =>
            k == "DICTADO_ALERT_URL" ? "http://localhost:8791/api/chat?agent=asistente-windows" : null));

        options.AssistantAlertsEnabled = true;
        var resolved = AssistantNotifier.ResolveConfiguredEndpoint(options, _ => null);
        Assert.Equal(AssistantNotifier.DefaultEndpoint, resolved?.AbsoluteUri);

        // When opt-in is enabled, a valid loopback DICTADO_ALERT_URL overrides the configured URL.
        var envUri = AssistantNotifier.ResolveConfiguredEndpoint(options, k =>
            k == "DICTADO_ALERT_URL" ? "http://localhost:8791/api/chat?agent=asistente-windows" : null);
        Assert.Equal("http://localhost:8791/api/chat?agent=asistente-windows", envUri?.AbsoluteUri);

        // Non-loopback env override is still rejected even when opt-in is enabled.
        Assert.Null(AssistantNotifier.ResolveConfiguredEndpoint(options, k =>
            k == "DICTADO_ALERT_URL" ? "https://evil.example/hook" : null));
    }

    [Fact]
    public async Task SendsStructuredDesktopPopupNotificationWithoutUacBypassOrAudio()
    {
        HttpRequestMessage? capturedRequest = null;
        string? capturedBody = null;

        using var handler = new CaptureHandler(async (req, _) =>
        {
            capturedRequest = req;
            capturedBody = req.Content != null ? await req.Content.ReadAsStringAsync() : null;
            return new HttpResponseMessage(HttpStatusCode.OK);
        });

        var notifier = new AssistantNotifier(handler);
        var endpoint = AssistantNotifier.ValidateLocalEndpoint(AssistantNotifier.DefaultEndpoint);
        var payload = AssistantNotifier.BuildDesktopPopupPayload("Confirmar guardado", "notepad", "boton_pastilla");

        bool sent = await notifier.SendAsync(payload, endpoint);
        Assert.True(sent);
        Assert.NotNull(capturedRequest);
        Assert.Equal(HttpMethod.Post, capturedRequest!.Method);
        Assert.Equal(AssistantNotifier.DefaultEndpoint, capturedRequest.RequestUri?.AbsoluteUri);
        Assert.NotNull(capturedBody);

        using var doc = JsonDocument.Parse(capturedBody!);
        var root = doc.RootElement;
        Assert.Equal("windows", root.GetProperty("nodo").GetString());
        Assert.Equal("dictado-apliarte", root.GetProperty("modulo").GetString());
        Assert.Equal("aviso_ventana_escritorio", root.GetProperty("tipo").GetString());
        Assert.Equal("Confirmar guardado", root.GetProperty("detalles").GetProperty("ventana").GetString());
        Assert.Equal("notepad", root.GetProperty("detalles").GetProperty("proceso").GetString());
        Assert.Equal("boton_pastilla", root.GetProperty("detalles").GetProperty("origen").GetString());
        Assert.Contains("Sin interacción con UAC", root.GetProperty("mensaje").GetString());
        Assert.Equal(root.GetProperty("mensaje").GetString(), root.GetProperty("text").GetString());
    }

    [Fact]
    public async Task NonSuccessResponseReturnsFalse()
    {
        using var handler = new CaptureHandler((_, _) => Task.FromResult(new HttpResponseMessage(HttpStatusCode.ServiceUnavailable)));
        var notifier = new AssistantNotifier(handler);
        var endpoint = AssistantNotifier.ValidateLocalEndpoint(AssistantNotifier.DefaultEndpoint);
        var payload = AssistantNotifier.BuildMicrophoneErrorPayload();

        Assert.False(await notifier.SendAsync(payload, endpoint));
    }

    [Fact]
    public void LaunchAtLoginManagerTogglesPerUserCommand()
    {
        var store = new MemoryStartupRegistry();
        var mgr = new LaunchAtLoginManager(store, () => @"C:\Apps\DictadoApliArte.exe");

        Assert.False(mgr.IsEnabled());
        Assert.True(mgr.TrySetEnabled(true, out var err));
        Assert.Null(err);
        Assert.True(mgr.IsEnabled());
        Assert.Equal("\"C:\\Apps\\DictadoApliArte.exe\"", store.GetCommand(LaunchAtLoginManager.AppValueName));

        Assert.True(mgr.TrySetEnabled(false, out err));
        Assert.Null(err);
        Assert.False(mgr.IsEnabled());
    }

    sealed class MemoryStartupRegistry : IStartupRegistry
    {
        readonly Dictionary<string, string> values = new(StringComparer.OrdinalIgnoreCase);
        public string? GetCommand(string appName) => values.GetValueOrDefault(appName);
        public void SetCommand(string appName, string command) => values[appName] = command;
        public void DeleteCommand(string appName) => values.Remove(appName);
    }

    sealed class CaptureHandler(Func<HttpRequestMessage, CancellationToken, Task<HttpResponseMessage>> onSend) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
            => onSend(request, cancellationToken);
    }
}
