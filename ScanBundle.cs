using System;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Reflection;
using System.Security.AccessControl;
using System.Security.Principal;

[assembly: AssemblyTitle("Legacy Patcher Offline Scan")]
[assembly: AssemblyDescription("Windows Server offline update scanner")]
[assembly: AssemblyVersion("1.2.1.0")]

internal sealed class ScanBundle : IDisposable
{
    internal static readonly Assembly Assembly = typeof(ScanBundle).Assembly;

    private readonly string work;
    private readonly string script;
    private readonly string cabinet;
    internal string ResultPath { get; private set; }

    internal static DateTime CatalogTimestamp
    {
        get
        {
            using (var metadata = new StreamReader(Assembly.GetManifestResourceStream("CatalogTimestamp")))
            {
                return DateTime.ParseExact(metadata.ReadToEnd().Trim(), "o", CultureInfo.InvariantCulture,
                    DateTimeStyles.RoundtripKind);
            }
        }
    }

    internal ScanBundle() : this(true)
    {
    }

    internal ScanBundle(bool extractCatalog)
    {
        string windows = Environment.GetFolderPath(Environment.SpecialFolder.Windows);
        work = Path.Combine(windows, "Temp", "LegacyPatcher-" + Guid.NewGuid().ToString("N"));
        script = Path.Combine(work, "Scan-WindowsServer.ps1");
        cabinet = Path.Combine(work, "wsusscn2.cab");
        ResultPath = Path.Combine(work, "results.xml");

        var permissions = new DirectorySecurity();
        permissions.SetAccessRuleProtection(true, false);
        foreach (var role in new[] { WellKnownSidType.BuiltinAdministratorsSid, WellKnownSidType.LocalSystemSid })
        {
            permissions.AddAccessRule(new FileSystemAccessRule(new SecurityIdentifier(role, null),
                FileSystemRights.FullControl, InheritanceFlags.ContainerInherit | InheritanceFlags.ObjectInherit,
                PropagationFlags.None, AccessControlType.Allow));
        }

        Directory.CreateDirectory(work, permissions);
        try
        {
            if (extractCatalog)
            {
                Extract("wsusscn2.cab", cabinet);
                File.SetLastWriteTimeUtc(cabinet, CatalogTimestamp);
            }
            Extract("Scan-WindowsServer.ps1", script);
        }
        catch
        {
            Dispose();
            throw;
        }
    }

    internal ProcessStartInfo StartInfo(string arguments, bool interactive = true)
    {
        string powerShell = Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe");
        return new ProcessStartInfo(powerShell, "-NoLogo -NoProfile" + (interactive ? "" : " -NonInteractive") +
            " -File \"" + script + "\"" + arguments)
        {
            UseShellExecute = false,
            CreateNoWindow = !interactive,
            RedirectStandardError = !interactive
        };
    }

    public void Dispose()
    {
        try
        {
            File.Delete(ResultPath);
            File.Delete(script);
            File.Delete(cabinet);
            Directory.Delete(work);
        }
        catch (Exception error)
        {
            Console.Error.WriteLine("Temporary files could not be removed from " + work + ". " + error.Message);
        }
    }

    private static void Extract(string resource, string path)
    {
        using (Stream input = Assembly.GetManifestResourceStream(resource))
        using (var output = new FileStream(path, FileMode.CreateNew, FileAccess.Write))
        {
            input.CopyTo(output);
        }
    }
}
