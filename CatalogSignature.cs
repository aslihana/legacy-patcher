using System;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.Cryptography.X509Certificates;
using System.Text.RegularExpressions;

internal static class CatalogSignature
{
    internal static void RequireTrustedMicrosoftSignature(FileStream file)
    {
        // Match the build's Authenticode and Microsoft publisher checks using local Windows trust only.
        var action = new Guid("00AAC56B-CD44-11D0-8CC2-00C04FC295EE"); // WINTRUST_ACTION_GENERIC_VERIFY_V2
        IntPtr path = Marshal.StringToHGlobalUni(file.Name);
        IntPtr fileInfo = IntPtr.Zero;
        var trust = new WinTrustData
        {
            Size = (uint)Marshal.SizeOf(typeof(WinTrustData)),
            UIChoice = 2, // WTD_UI_NONE
            UnionChoice = 1, // WTD_CHOICE_FILE
            StateAction = 1, // WTD_STATEACTION_VERIFY
            Flags = 0x1000 | 0x10 // WTD_CACHE_ONLY_URL_RETRIEVAL | WTD_REVOCATION_CHECK_NONE
        };

        try
        {
            var info = new WinTrustFileInfo
            {
                Size = (uint)Marshal.SizeOf(typeof(WinTrustFileInfo)),
                Path = path,
                Handle = file.SafeFileHandle.DangerousGetHandle()
            };
            fileInfo = Marshal.AllocHGlobal((int)info.Size);
            Marshal.StructureToPtr(info, fileInfo, false);
            trust.File = fileInfo;

            int result = WinVerifyTrust(new IntPtr(-1), ref action, ref trust);
            if (result != 0)
            {
                throw new InvalidDataException(string.Format(
                    "The selected CAB must have a trusted Microsoft signature. Windows trust error 0x{0:X8}.", result));
            }

            IntPtr provider = WTHelperProvDataFromStateData(trust.State);
            IntPtr signer = provider == IntPtr.Zero ? IntPtr.Zero : WTHelperGetProvSignerFromChain(provider, 0, false, 0);
            IntPtr signingCertificate = signer == IntPtr.Zero ? IntPtr.Zero : WTHelperGetProvCertFromChain(signer, 0);
            if (signingCertificate != IntPtr.Zero)
            {
                var certificate = (ProviderCertificate)Marshal.PtrToStructure(signingCertificate, typeof(ProviderCertificate));
                if (certificate.Context != IntPtr.Zero)
                {
                    using (var x509 = new X509Certificate2(certificate.Context))
                    {
                        if (Regex.IsMatch(x509.Subject, @"(?:^|,\s*)O=Microsoft Corporation(?:,|$)",
                            RegexOptions.IgnoreCase | RegexOptions.CultureInvariant))
                        {
                            return;
                        }
                    }
                }
            }
            throw new InvalidDataException("The selected CAB must be signed by Microsoft Corporation.");
        }
        finally
        {
            if (trust.State != IntPtr.Zero)
            {
                trust.StateAction = 2; // WTD_STATEACTION_CLOSE
                WinVerifyTrust(new IntPtr(-1), ref action, ref trust);
            }
            Marshal.FreeHGlobal(fileInfo);
            Marshal.FreeHGlobal(path);
        }
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct WinTrustFileInfo
    {
        internal uint Size;
        internal IntPtr Path;
        internal IntPtr Handle;
        internal IntPtr KnownSubject;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct WinTrustData
    {
        internal uint Size;
        internal IntPtr PolicyCallbackData;
        internal IntPtr SIPClientData;
        internal uint UIChoice;
        internal uint RevocationChecks;
        internal uint UnionChoice;
        internal IntPtr File;
        internal uint StateAction;
        internal IntPtr State;
        internal IntPtr URLReference;
        internal uint Flags;
        internal uint UIContext;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct ProviderCertificate
    {
        internal uint Size;
        internal IntPtr Context;
    }

    [DllImport("wintrust.dll", ExactSpelling = true)]
    private static extern int WinVerifyTrust(IntPtr window, ref Guid action, ref WinTrustData data);

    [DllImport("wintrust.dll", ExactSpelling = true)]
    private static extern IntPtr WTHelperProvDataFromStateData(IntPtr state);

    [DllImport("wintrust.dll", ExactSpelling = true)]
    private static extern IntPtr WTHelperGetProvSignerFromChain(IntPtr provider, uint index,
        [MarshalAs(UnmanagedType.Bool)] bool counterSigner, uint counterSignerIndex);

    [DllImport("wintrust.dll", ExactSpelling = true)]
    private static extern IntPtr WTHelperGetProvCertFromChain(IntPtr signer, uint certificateIndex);
}
