using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Windows.Forms;
using Microsoft.Win32;

namespace KairoUninstaller
{
    static class Program
    {
        [DllImport("user32.dll", SetLastError = true, CharSet = CharSet.Auto)]
        static extern IntPtr SendMessageTimeout(IntPtr hWnd, uint msg, UIntPtr wParam, string lParam, uint fuFlags, uint uTimeout, out UIntPtr lpdwResult);

        [STAThread]
        static void Main(string[] args)
        {
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);

            bool silent = false;
            foreach (string a in args)
            {
                if (string.Equals(a, "/S", StringComparison.OrdinalIgnoreCase) || string.Equals(a, "--silent", StringComparison.OrdinalIgnoreCase))
                    silent = true;
            }

            if (!silent)
            {
                DialogResult ans = MessageBox.Show(
                    "Remove KAIRO Media Player binaries (mpv, yt-dlp, Deno), shortcuts, and User PATH entry?\n\nYour media files and personal library/history in %APPDATA%\\mpv will be preserved.",
                    "Uninstall KAIRO Media Player",
                    MessageBoxButtons.YesNo,
                    MessageBoxIcon.Question);
                if (ans != DialogResult.Yes) return;
            }

            string installDir = Path.GetDirectoryName(Application.ExecutablePath);
            string binDir = Path.Combine(installDir, "bin");

            try
            {
                string userPath = Environment.GetEnvironmentVariable("Path", EnvironmentVariableTarget.User) ?? "";
                string[] parts = userPath.Split(new[] { ';' }, StringSplitOptions.RemoveEmptyEntries);
                List<string> kept = new List<string>();
                string targetNorm = binDir.TrimEnd('\\').ToLowerInvariant();
                foreach (string p in parts)
                {
                    if (p.Trim().TrimEnd('\\').ToLowerInvariant() != targetNorm)
                        kept.Add(p);
                }
                Environment.SetEnvironmentVariable("Path", string.Join(";", kept.ToArray()), EnvironmentVariableTarget.User);
                UIntPtr res;
                SendMessageTimeout((IntPtr)0xffff, 0x001A, UIntPtr.Zero, "Environment", 2, 2000, out res);
            }
            catch { }

            try
            {
                string startLnk = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Programs), "KAIRO Media Player.lnk");
                string deskLnk = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory), "KAIRO Media Player.lnk");
                if (File.Exists(startLnk)) File.Delete(startLnk);
                if (File.Exists(deskLnk)) File.Delete(deskLnk);
            }
            catch { }

            try
            {
                Registry.CurrentUser.DeleteSubKeyTree(@"Software\Microsoft\Windows\CurrentVersion\Uninstall\KAIROMediaPlayer", false);
            }
            catch { }

            if (!silent)
            {
                MessageBox.Show(
                    "KAIRO Media Player has been uninstalled.\nYour media files and saved configuration in %APPDATA%\\mpv were kept.",
                    "KAIRO Uninstaller",
                    MessageBoxButtons.OK,
                    MessageBoxIcon.Information);
            }

            try
            {
                ProcessStartInfo psi = new ProcessStartInfo();
                psi.FileName = "cmd.exe";
                psi.Arguments = "/C ping 127.0.0.1 -n 3 > nul & rmdir /S /Q \"" + installDir + "\"";
                psi.WindowStyle = ProcessWindowStyle.Hidden;
                psi.CreateNoWindow = true;
                Process.Start(psi);
            }
            catch { }
        }
    }
}
