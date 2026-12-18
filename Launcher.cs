using System;
using System.Diagnostics;
using System.Security.Principal;

internal static class Launcher
{
    private static int Main(string[] args)
    {
        if (args.Length == 1 && args[0] == "--help")
        {
            Console.WriteLine("Legacy Patcher for Windows Server 2022");
            Console.WriteLine("Run from an elevated terminal. The tool reports missing updates.");
            Console.WriteLine("Usage: LegacyPatcher.exe [--use-defaults]");
            return 0;
        }

        bool useDefaults = args.Length == 1 && args[0] == "--use-defaults";
        if (args.Length != 0 && !useDefaults)
        {
            Console.Error.WriteLine("Usage: LegacyPatcher.exe [--use-defaults | --help]");
            return 2;
        }

        using (WindowsIdentity user = WindowsIdentity.GetCurrent())
        {
            if (!new WindowsPrincipal(user).IsInRole(WindowsBuiltInRole.Administrator))
            {
                Console.Error.WriteLine("Open a terminal as Administrator and run LegacyPatcher.exe again.");
                return 1;
            }
        }

        try
        {
            Console.WriteLine("Extracting the bundled Microsoft catalog...");
            using (var bundle = new ScanBundle())
            using (Process process = Process.Start(bundle.StartInfo(useDefaults ? " -UseDefaults" : "")))
            {
                process.WaitForExit();
                return process.ExitCode;
            }
        }
        catch (Exception error)
        {
            Console.Error.WriteLine(error.Message);
            return 1;
        }
    }
}
