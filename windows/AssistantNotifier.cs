using System;
using System.Collections.Generic;
using System.Net.Http;
using System.Net.Http.Json;
using System.Text.Json.Serialization;
using System.Threading;
using System.Threading.Tasks;

namespace Dictado;

public sealed record DesktopNotificationPayload(
    [property: JsonPropertyName("text")] string Text,
    [property: JsonPropertyName("mensaje")] string Mensaje,
    [property: JsonPropertyName("nodo")] string Nodo,
    [property: JsonPropertyName("modulo")] string Modulo,
    [property: JsonPropertyName("tipo")] string Tipo,
    [property: JsonPropertyName("nivel")] string Nivel,
    [property: JsonPropertyName("timestamp")] string Timestamp,
    [property: JsonPropertyName("detalles")] Dictionary<string, string>? Detalles = null);

/// <summary>
/// Sends opt-in local loopback notifications to asistente-windows for normal desktop pop-ups
/// and microphone errors. Strictly loopback-only, zero redirects, zero audio/dictated text,
/// and zero UAC Secure Desktop interaction or bypass.
/// </summary>
public sealed class AssistantNotifier
{
    public const string DefaultEndpoint = "http://127.0.0.1:8791/api/chat?agent=asistente-windows";

    readonly Func<HttpClient> clientFactory;

    public AssistantNotifier(HttpMessageHandler? handler = null)
    {
        clientFactory = handler != null
            ? () => new HttpClient(handler, disposeHandler: false) { Timeout = TimeSpan.FromSeconds(3) }
            : () => new HttpClient(new HttpClientHandler
            {
                AllowAutoRedirect = false,
                UseProxy = false
            })
            {
                Timeout = TimeSpan.FromSeconds(3)
            };
    }

    public static Uri? ValidateLocalEndpoint(string? value)
    {
        if (string.IsNullOrWhiteSpace(value)) return null;
        var trimmed = value.Trim();
        if (!Uri.TryCreate(trimmed, UriKind.Absolute, out var uri)) return null;
        if (uri.Scheme is not ("http" or "https")) return null;
        if (!string.IsNullOrEmpty(uri.UserInfo)) return null;
        if (!string.IsNullOrEmpty(uri.Fragment)) return null;
        if (uri.Port is < 1 or > 65535) return null;

        string host = uri.Host.ToLowerInvariant();
        if (host is not ("127.0.0.1" or "localhost" or "::1" or "[::1]"))
            return null;

        return uri;
    }

    public static Uri? ResolveConfiguredEndpoint(Preferences options, Func<string, string?>? getEnv = null)
    {
        if (!options.AssistantAlertsEnabled) return null;

        var env = (getEnv ?? Environment.GetEnvironmentVariable)("DICTADO_ALERT_URL");
        if (!string.IsNullOrWhiteSpace(env))
            return ValidateLocalEndpoint(env);

        var configured = string.IsNullOrWhiteSpace(options.AssistantAlertUrl)
            ? DefaultEndpoint
            : options.AssistantAlertUrl;
        return ValidateLocalEndpoint(configured);
    }

    public static DesktopNotificationPayload BuildDesktopPopupPayload(
        string? windowTitle,
        string? processName,
        string triggerSource,
        DateTimeOffset? now = null)
    {
        string safeWindow = string.IsNullOrWhiteSpace(windowTitle)
            ? "Ventana normal de escritorio sin título visible"
            : windowTitle.Trim();
        if (safeWindow.Length > 180) safeWindow = safeWindow[..180];

        string safeProcess = string.IsNullOrWhiteSpace(processName)
            ? "desconocido"
            : processName.Trim();
        if (safeProcess.Length > 64) safeProcess = safeProcess[..64];

        string message = $"Aviso desde Dictado ApliArte en Windows: ventana activa «{safeWindow}» (proceso: {safeProcess}). Revisa el diálogo normal de escritorio en persona o por escritorio remoto. Sin interacción con UAC.";
        var details = new Dictionary<string, string>
        {
            ["ventana"] = safeWindow,
            ["proceso"] = safeProcess,
            ["origen"] = triggerSource
        };

        return new DesktopNotificationPayload(
            Text: message,
            Mensaje: message,
            Nodo: "windows",
            Modulo: "dictado-apliarte",
            Tipo: "aviso_ventana_escritorio",
            Nivel: "aviso",
            Timestamp: (now ?? DateTimeOffset.UtcNow).ToString("O"),
            Detalles: details);
    }

    public static DesktopNotificationPayload BuildMicrophoneErrorPayload(DateTimeOffset? now = null)
    {
        const string message = "Revisa el micrófono y los permisos en Windows.";
        return new DesktopNotificationPayload(
            Text: message,
            Mensaje: message,
            Nodo: "windows",
            Modulo: "dictado-apliarte",
            Tipo: "microfono",
            Nivel: "aviso",
            Timestamp: (now ?? DateTimeOffset.UtcNow).ToString("O"));
    }

    public async Task<bool> SendAsync(
        DesktopNotificationPayload payload,
        Uri? endpoint,
        CancellationToken cancellationToken = default)
    {
        if (endpoint == null || ValidateLocalEndpoint(endpoint.AbsoluteUri) == null)
            return false;

        using var client = clientFactory();
        try
        {
            using var response = await client.PostAsJsonAsync(endpoint, payload, cancellationToken);
            return response.IsSuccessStatusCode;
        }
        catch (HttpRequestException)
        {
            return false;
        }
        catch (TaskCanceledException)
        {
            return false;
        }
    }
}
