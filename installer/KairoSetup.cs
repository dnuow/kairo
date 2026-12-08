// Historical 0.6.5 installer source, retained for reference only.
// It targets the retired r6.5-system layout. Do not build release installers
// from this file; the supported Windows installer is KairoSetup.iss.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.IO.Compression;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Windows.Forms;
using Microsoft.Win32;

namespace KairoSetup
{
    static class NativeMethods
    {
        [DllImport("user32.dll", SetLastError = true, CharSet = CharSet.Auto)]
        public static extern IntPtr SendMessageTimeout(IntPtr hWnd, uint msg, UIntPtr wParam, string lParam, uint fuFlags, uint uTimeout, out UIntPtr lpdwResult);

        [DllImport("gdi32.dll", CharSet = CharSet.Unicode)]
        public static extern int AddFontResourceW(string lpFileName);

        [DllImport("user32.dll")]
        public static extern bool SetProcessDPIAware();
    }

    public class ExistingInstallInfo
    {
        public bool IsInstalled;
        public string CurrentVersion;
        public string InstallDir;
        public string ExistingMpvExe;
        public bool HasExistingMpvConf;
        public bool HasDesktopShortcut;
        public bool HasStartMenuShortcut;
    }

    public class InstallOptions
    {
        public bool IsUpdateMode;
        public string InstallDir;
        public string MpvConfigDir;
        public string FallbackMpvExe;
        public bool InstallBinaries;
        public bool KeepExistingConfigs;
        public bool AddToPath;
        public bool InstallFonts;
        public bool CreateDesktopShortcut;
        public bool CreateStartMenuShortcut;
        public bool RegisterUninstall;
        public bool CloseRunningInstances;
    }

    public class SetupForm : Form
    {
        private RadioButton rbUpdate;
        private RadioButton rbFresh;
        private Label lblDetected;
        private Label lblDir;
        private TextBox txtInstallDir;
        private Button btnBrowse;
        private CheckBox chkBinaries;
        private CheckBox chkKeepConf;
        private CheckBox chkPath;
        private CheckBox chkFonts;
        private CheckBox chkDesktop;
        private CheckBox chkStartMenu;
        private CheckBox chkAppsReg;
        private CheckBox chkLaunch;
        private ProgressBar progressBar;
        private Label lblStatus;
        private Button btnInstall;
        private Button btnCancel;
        private bool installing;
        private bool finished;
        private string installedMpvPath;
        private readonly ExistingInstallInfo existing;
        private readonly string mpvConfigDir;

        public SetupForm()
        {
            mpvConfigDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "mpv");
            existing = InstallerEngine.DetectExisting(mpvConfigDir);

            Text = existing.IsInstalled
                ? "KAIRO Media Player — Updater & Setup (R6.5 Studio)"
                : "KAIRO Media Player — Windows Setup (R6.5 Studio)";
            ClientSize = new Size(576, 514);
            FormBorderStyle = FormBorderStyle.FixedDialog;
            MaximizeBox = false;
            StartPosition = FormStartPosition.CenterScreen;
            BackColor = Color.FromArgb(24, 34, 26);
            ForeColor = Color.FromArgb(230, 237, 226);
            Font = new Font("Segoe UI", 9.5F, FontStyle.Regular);
            try { Icon = Icon.ExtractAssociatedIcon(Assembly.GetExecutingAssembly().Location); } catch { }

            Panel header = new Panel();
            header.Dock = DockStyle.Top;
            header.Height = 76;
            header.BackColor = Color.FromArgb(16, 25, 19);
            Controls.Add(header);

            Panel accentLine = new Panel();
            accentLine.Dock = DockStyle.Bottom;
            accentLine.Height = 2;
            accentLine.BackColor = Color.FromArgb(128, 181, 139);
            header.Controls.Add(accentLine);

            Label lblBrand = new Label();
            lblBrand.Text = "K A I R O   M E D I A   P L A Y E R";
            lblBrand.Font = new Font("Segoe UI Light", 17F, FontStyle.Regular);
            lblBrand.ForeColor = Color.FromArgb(236, 243, 232);
            lblBrand.Location = new Point(22, 14);
            lblBrand.AutoSize = true;
            header.Controls.Add(lblBrand);

            Label lblSub = new Label();
            lblSub.Text = "R6.5 Studio  •  Installer & In-Place Updater (mpv, yt-dlp, Deno & Fonts)";
            lblSub.Font = new Font("Segoe UI", 9F, FontStyle.Regular);
            lblSub.ForeColor = Color.FromArgb(163, 185, 168);
            lblSub.Location = new Point(24, 46);
            lblSub.AutoSize = true;
            header.Controls.Add(lblSub);

            Panel modePanel = new Panel();
            modePanel.Location = new Point(24, 88);
            modePanel.Size = new Size(528, 62);
            modePanel.BackColor = Color.FromArgb(18, 27, 21);
            modePanel.BorderStyle = BorderStyle.FixedSingle;
            Controls.Add(modePanel);

            lblDetected = new Label();
            lblDetected.Location = new Point(12, 8);
            lblDetected.Size = new Size(502, 20);
            lblDetected.Font = new Font("Segoe UI", 9F, FontStyle.Bold);
            lblDetected.ForeColor = existing.IsInstalled
                ? Color.FromArgb(169, 218, 178)
                : Color.FromArgb(210, 222, 212);
            lblDetected.Text = existing.IsInstalled
                ? "Existing installation found (" + existing.CurrentVersion + ") — library, history & settings kept"
                : "No previous KAIRO installation found — ready for fresh setup";
            modePanel.Controls.Add(lblDetected);

            rbUpdate = new RadioButton();
            rbUpdate.Text = "Update existing KAIRO";
            rbUpdate.Location = new Point(14, 32);
            rbUpdate.Size = new Size(210, 22);
            rbUpdate.ForeColor = Color.FromArgb(230, 237, 226);
            rbUpdate.Checked = existing.IsInstalled;
            rbUpdate.CheckedChanged += OnModeChanged;
            modePanel.Controls.Add(rbUpdate);

            rbFresh = new RadioButton();
            rbFresh.Text = "Fresh / full installation";
            rbFresh.Location = new Point(240, 32);
            rbFresh.Size = new Size(220, 22);
            rbFresh.ForeColor = Color.FromArgb(230, 237, 226);
            rbFresh.Checked = !existing.IsInstalled;
            rbFresh.CheckedChanged += OnModeChanged;
            modePanel.Controls.Add(rbFresh);

            lblDir = new Label();
            lblDir.Text = "Application folder (mpv, yt-dlp, Deno):";
            lblDir.Location = new Point(24, 160);
            lblDir.AutoSize = true;
            lblDir.ForeColor = Color.FromArgb(163, 185, 168);
            Controls.Add(lblDir);

            txtInstallDir = new TextBox();
            txtInstallDir.Location = new Point(24, 182);
            txtInstallDir.Size = new Size(438, 26);
            txtInstallDir.BackColor = Color.FromArgb(15, 22, 17);
            txtInstallDir.ForeColor = Color.FromArgb(236, 243, 232);
            txtInstallDir.BorderStyle = BorderStyle.FixedSingle;
            txtInstallDir.Text = existing.InstallDir;
            Controls.Add(txtInstallDir);

            btnBrowse = new Button();
            btnBrowse.Text = "Browse...";
            btnBrowse.Location = new Point(470, 181);
            btnBrowse.Size = new Size(82, 27);
            btnBrowse.FlatStyle = FlatStyle.Flat;
            btnBrowse.BackColor = Color.FromArgb(44, 66, 51);
            btnBrowse.ForeColor = Color.FromArgb(236, 243, 232);
            btnBrowse.FlatAppearance.BorderColor = Color.FromArgb(90, 128, 100);
            btnBrowse.Click += delegate
            {
                using (FolderBrowserDialog fbd = new FolderBrowserDialog())
                {
                    fbd.Description = "Choose KAIRO installation directory";
                    fbd.SelectedPath = txtInstallDir.Text;
                    if (fbd.ShowDialog(this) == DialogResult.OK && !string.IsNullOrWhiteSpace(fbd.SelectedPath))
                        txtInstallDir.Text = fbd.SelectedPath;
                }
            };
            Controls.Add(btnBrowse);

            chkBinaries = MakeCheck("Install / update bundled binaries (mpv, yt-dlp, Deno)", 220, 528, true);
            chkBinaries.CheckedChanged += delegate
            {
                if (!installing)
                {
                    bool binOn = chkBinaries.Checked;
                    txtInstallDir.Enabled = binOn;
                    btnBrowse.Enabled = binOn;
                    chkPath.Enabled = binOn;
                    chkAppsReg.Enabled = binOn;
                }
            };

            chkKeepConf = MakeCheck("Keep existing mpv.conf and input.conf (preserves custom player tweaks)", 246, 528, existing.IsInstalled && existing.HasExistingMpvConf);
            chkPath = MakeCheck("Add mpv, yt-dlp, and Deno to your User PATH", 272, 528, true);
            chkFonts = MakeCheck("Install / refresh bundled KAIRO studio typefaces", 298, 528, true);

            chkDesktop = MakeCheck("Create Desktop shortcut", 324, 240, existing.IsInstalled ? existing.HasDesktopShortcut : true);
            chkStartMenu = MakeCheck("Create Start Menu shortcut", 324, 260, existing.IsInstalled ? existing.HasStartMenuShortcut : true);
            chkStartMenu.Location = new Point(280, 324);

            chkAppsReg = MakeCheck("Register KAIRO in Windows Installed Apps (with Uninstaller)", 350, 528, true);

            chkLaunch = MakeCheck("Launch KAIRO Media Player now", 384, 528, true);
            chkLaunch.Visible = false;
            chkLaunch.ForeColor = Color.FromArgb(169, 214, 175);

            lblStatus = new Label();
            lblStatus.Location = new Point(24, 396);
            lblStatus.Size = new Size(528, 20);
            lblStatus.ForeColor = Color.FromArgb(163, 185, 168);
            Controls.Add(lblStatus);

            progressBar = new ProgressBar();
            progressBar.Location = new Point(24, 422);
            progressBar.Size = new Size(528, 18);
            progressBar.Minimum = 0;
            progressBar.Maximum = 100;
            Controls.Add(progressBar);

            btnInstall = new Button();
            btnInstall.Location = new Point(362, 458);
            btnInstall.Size = new Size(104, 34);
            btnInstall.FlatStyle = FlatStyle.Flat;
            btnInstall.BackColor = Color.FromArgb(66, 114, 80);
            btnInstall.ForeColor = Color.White;
            btnInstall.FlatAppearance.BorderColor = Color.FromArgb(132, 194, 146);
            btnInstall.Click += OnInstallClick;
            Controls.Add(btnInstall);

            btnCancel = new Button();
            btnCancel.Text = "Cancel";
            btnCancel.Location = new Point(474, 458);
            btnCancel.Size = new Size(78, 34);
            btnCancel.FlatStyle = FlatStyle.Flat;
            btnCancel.BackColor = Color.FromArgb(30, 44, 34);
            btnCancel.ForeColor = Color.FromArgb(210, 222, 212);
            btnCancel.FlatAppearance.BorderColor = Color.FromArgb(68, 92, 74);
            btnCancel.Click += delegate
            {
                if (!installing) Close();
            };
            Controls.Add(btnCancel);

            ApplyModeDefaults();
        }

        private void OnModeChanged(object sender, EventArgs e)
        {
            if (installing || finished) return;
            ApplyModeDefaults();
        }

        private void ApplyModeDefaults()
        {
            bool update = rbUpdate.Checked;
            btnInstall.Text = update ? "Update" : "Install";
            chkKeepConf.Checked = update && existing.HasExistingMpvConf;
            if (update && existing.IsInstalled)
            {
                chkDesktop.Checked = existing.HasDesktopShortcut;
                chkStartMenu.Checked = existing.HasStartMenuShortcut || !existing.IsInstalled;
                lblStatus.Text = "Ready to update KAIRO Media Player to R6.5 Studio.";
            }
            else
            {
                chkBinaries.Checked = true;
                chkDesktop.Checked = true;
                chkStartMenu.Checked = true;
                lblStatus.Text = "Ready to install KAIRO Media Player R6.5 Studio.";
            }
        }

        private CheckBox MakeCheck(string label, int top, int width, bool isChecked)
        {
            CheckBox cb = new CheckBox();
            cb.Text = label;
            cb.Location = new Point(24, top);
            cb.Size = new Size(width, 22);
            cb.Checked = isChecked;
            cb.ForeColor = Color.FromArgb(224, 234, 226);
            Controls.Add(cb);
            return cb;
        }

        private void SetControlsEnabled(bool enabled)
        {
            rbUpdate.Enabled = enabled;
            rbFresh.Enabled = enabled;
            chkBinaries.Enabled = enabled;
            txtInstallDir.Enabled = enabled && chkBinaries.Checked;
            btnBrowse.Enabled = enabled && chkBinaries.Checked;
            chkKeepConf.Enabled = enabled;
            chkPath.Enabled = enabled && chkBinaries.Checked;
            chkFonts.Enabled = enabled;
            chkDesktop.Enabled = enabled;
            chkStartMenu.Enabled = enabled;
            chkAppsReg.Enabled = enabled && chkBinaries.Checked;
            btnCancel.Enabled = enabled;
        }

        private void UpdateProgress(int pct, string status)
        {
            if (InvokeRequired)
            {
                BeginInvoke((Action)(() => UpdateProgress(pct, status)));
                return;
            }
            progressBar.Value = Math.Max(0, Math.Min(100, pct));
            lblStatus.Text = status;
        }

        private void OnInstallClick(object sender, EventArgs e)
        {
            if (finished)
            {
                if (chkLaunch.Checked && !string.IsNullOrEmpty(installedMpvPath) && File.Exists(installedMpvPath))
                {
                    try
                    {
                        ProcessStartInfo psi = new ProcessStartInfo(installedMpvPath);
                        psi.WorkingDirectory = Path.GetDirectoryName(installedMpvPath);
                        Process.Start(psi);
                    }
                    catch { }
                }
                Close();
                return;
            }

            if (installing) return;
            string installDir = txtInstallDir.Text.Trim();
            if (chkBinaries.Checked && string.IsNullOrEmpty(installDir))
            {
                MessageBox.Show(this, "Please select a valid installation directory.", "KAIRO Setup", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                return;
            }

            bool isUpdate = rbUpdate.Checked;
            installing = true;
            SetControlsEnabled(false);
            btnInstall.Enabled = false;

            InstallOptions opts = new InstallOptions
            {
                IsUpdateMode = isUpdate,
                InstallDir = installDir,
                MpvConfigDir = mpvConfigDir,
                FallbackMpvExe = existing.ExistingMpvExe,
                InstallBinaries = chkBinaries.Checked,
                KeepExistingConfigs = chkKeepConf.Checked,
                AddToPath = chkBinaries.Checked && chkPath.Checked,
                InstallFonts = chkFonts.Checked,
                CreateDesktopShortcut = chkDesktop.Checked,
                CreateStartMenuShortcut = chkStartMenu.Checked,
                RegisterUninstall = chkBinaries.Checked && chkAppsReg.Checked,
                CloseRunningInstances = true
            };

            Thread worker = new Thread(delegate()
            {
                try
                {
                    installedMpvPath = InstallerEngine.Run(opts, UpdateProgress);
                    BeginInvoke((Action)(() =>
                    {
                        installing = false;
                        finished = true;
                        UpdateProgress(100, isUpdate
                            ? "Update complete! KAIRO Media Player is now on R6.5 Studio."
                            : "Installation complete! KAIRO Media Player is ready.");
                        if (!string.IsNullOrEmpty(installedMpvPath) && File.Exists(installedMpvPath))
                        {
                            chkLaunch.Visible = true;
                        }
                        lblStatus.Location = new Point(24, 410);
                        progressBar.Location = new Point(24, 432);
                        btnInstall.Text = "Finish";
                        btnInstall.Enabled = true;
                        btnCancel.Visible = false;
                    }));
                }
                catch (Exception ex)
                {
                    BeginInvoke((Action)(() =>
                    {
                        installing = false;
                        SetControlsEnabled(true);
                        btnInstall.Enabled = true;
                        UpdateProgress(0, isUpdate ? "Update failed." : "Installation failed.");
                        MessageBox.Show(this, (isUpdate ? "Update error:\n\n" : "Installation error:\n\n") + ex.Message, "KAIRO Setup Error", MessageBoxButtons.OK, MessageBoxIcon.Error);
                    }));
                }
            });
            worker.IsBackground = true;
            worker.Start();
        }
    }

    public class SliceStream : Stream
    {
        private readonly Stream inner;
        private readonly long offset;
        private readonly long length;
        private long pos;

        public SliceStream(Stream innerStream, long startOffset, long sliceLength)
        {
            inner = innerStream;
            offset = startOffset;
            length = sliceLength;
            pos = 0;
            inner.Seek(offset, SeekOrigin.Begin);
        }

        public override bool CanRead { get { return true; } }
        public override bool CanSeek { get { return true; } }
        public override bool CanWrite { get { return false; } }
        public override long Length { get { return length; } }
        public override long Position
        {
            get { return pos; }
            set { Seek(value, SeekOrigin.Begin); }
        }

        public override int Read(byte[] buffer, int destOffset, int count)
        {
            long remaining = length - pos;
            if (remaining <= 0) return 0;
            int toRead = (int)Math.Min(count, remaining);
            inner.Seek(offset + pos, SeekOrigin.Begin);
            int read = inner.Read(buffer, destOffset, toRead);
            pos += read;
            return read;
        }

        public override long Seek(long seekOffset, SeekOrigin origin)
        {
            long next;
            if (origin == SeekOrigin.Begin) next = seekOffset;
            else if (origin == SeekOrigin.Current) next = pos + seekOffset;
            else next = length + seekOffset;
            if (next < 0) next = 0;
            if (next > length) next = length;
            pos = next;
            return pos;
        }

        public override void Flush() { }
        public override void SetLength(long value) { throw new NotSupportedException(); }
        public override void Write(byte[] buffer, int destOffset, int count) { throw new NotSupportedException(); }
    }

    public static class InstallerEngine
    {
        public const string TargetVersion = "0.6.5 (R6.5 Studio)";

        private static string ExtractJsonString(string json, string key)
        {
            if (string.IsNullOrEmpty(json)) return null;
            Match m = Regex.Match(json, "\"" + Regex.Escape(key) + "\"\\s*:\\s*\"((?:\\\\.|[^\"])*)\"");
            if (!m.Success) return null;
            return m.Groups[1].Value.Replace("\\\\", "\\").Replace("\\\"", "\"");
        }

        public static ExistingInstallInfo DetectExisting(string mpvConfigDir)
        {
            string defaultDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Programs", "KAIRO");
            ExistingInstallInfo info = new ExistingInstallInfo
            {
                IsInstalled = false,
                CurrentVersion = null,
                InstallDir = defaultDir,
                ExistingMpvExe = null,
                HasExistingMpvConf = File.Exists(Path.Combine(mpvConfigDir, "mpv.conf")),
                HasDesktopShortcut = File.Exists(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory), "KAIRO Media Player.lnk")),
                HasStartMenuShortcut = File.Exists(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Programs), "KAIRO Media Player.lnk"))
            };

            try
            {
                using (RegistryKey key = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Uninstall\KAIROMediaPlayer"))
                {
                    if (key != null)
                    {
                        string regLoc = key.GetValue("InstallLocation") as string;
                        string regVer = key.GetValue("DisplayVersion") as string;
                        if (!string.IsNullOrWhiteSpace(regLoc))
                        {
                            info.InstallDir = regLoc;
                            info.IsInstalled = true;
                        }
                        if (!string.IsNullOrWhiteSpace(regVer))
                            info.CurrentVersion = regVer;
                    }
                }
            }
            catch { }

            string runtimeFile = Path.Combine(mpvConfigDir, "kairo-runtime.json");
            if (File.Exists(runtimeFile))
            {
                try
                {
                    string json = File.ReadAllText(runtimeFile, Encoding.UTF8);
                    string rtVer = ExtractJsonString(json, "version");
                    string rtMpv = ExtractJsonString(json, "mpv");
                    if (!string.IsNullOrWhiteSpace(rtMpv))
                    {
                        info.ExistingMpvExe = rtMpv;
                        string parent = Path.GetDirectoryName(rtMpv);
                        if (!string.IsNullOrEmpty(parent) && string.Equals(Path.GetFileName(parent), "bin", StringComparison.OrdinalIgnoreCase))
                        {
                            string grandParent = Path.GetDirectoryName(parent);
                            if (!string.IsNullOrEmpty(grandParent) && !info.IsInstalled)
                                info.InstallDir = grandParent;
                        }
                    }
                    if (string.IsNullOrWhiteSpace(info.CurrentVersion) && !string.IsNullOrWhiteSpace(rtVer))
                        info.CurrentVersion = rtVer;
                    info.IsInstalled = true;
                }
                catch { }
            }

            string bootstrap = Path.Combine(mpvConfigDir, "kairo-modules", "r6.5-system", "core", "bootstrap.lua");
            if (File.Exists(bootstrap))
            {
                info.IsInstalled = true;
                try
                {
                    string lua = File.ReadAllText(bootstrap, Encoding.UTF8);
                    Match m = Regex.Match(lua, @"KAIRO_VERSION\s*=\s*'([^']+)'");
                    if (m.Success && !string.IsNullOrWhiteSpace(m.Groups[1].Value))
                        info.CurrentVersion = m.Groups[1].Value;
                }
                catch { }
            }
            else if (File.Exists(Path.Combine(mpvConfigDir, "scripts", "kairo.lua")))
            {
                info.IsInstalled = true;
            }

            if (File.Exists(Path.Combine(defaultDir, "bin", "mpv.exe")))
                info.IsInstalled = true;

            if (info.IsInstalled && string.IsNullOrWhiteSpace(info.CurrentVersion))
                info.CurrentVersion = "Installed";

            return info;
        }

        private static void CloseRunningKairoProcesses(string binDir, Action<int, string> report)
        {
            int selfPid = Process.GetCurrentProcess().Id;
            string[] helpers = new[] { "kairo-tray", "kairo-sound" };
            foreach (string name in helpers)
            {
                try
                {
                    foreach (Process p in Process.GetProcessesByName(name))
                    {
                        if (p.Id == selfPid) continue;
                        try { p.Kill(); p.WaitForExit(1500); } catch { }
                    }
                }
                catch { }
            }

            try
            {
                Process[] mpvProcs = Process.GetProcessesByName("mpv");
                if (mpvProcs.Length > 0)
                {
                    report(2, "Closing running KAIRO / mpv instance...");
                    string normBin = string.IsNullOrEmpty(binDir) ? "" : Path.GetFullPath(binDir).TrimEnd('\\').ToLowerInvariant();
                    foreach (Process p in mpvProcs)
                    {
                        if (p.Id == selfPid) continue;
                        bool shouldClose = true;
                        try
                        {
                            string modPath = p.MainModule != null ? p.MainModule.FileName : null;
                            if (!string.IsNullOrEmpty(modPath) && !string.IsNullOrEmpty(normBin))
                            {
                                shouldClose = true;
                            }
                        }
                        catch { }
                        if (!shouldClose) continue;
                        try
                        {
                            if (p.CloseMainWindow())
                            {
                                if (p.WaitForExit(1800)) continue;
                            }
                            p.Kill();
                            p.WaitForExit(1500);
                        }
                        catch { }
                    }
                }
            }
            catch { }
        }

        private static void CopyDirectory(string source, string dest)
        {
            Directory.CreateDirectory(dest);
            foreach (string file in Directory.GetFiles(source))
            {
                File.Copy(file, Path.Combine(dest, Path.GetFileName(file)), true);
            }
            foreach (string dir in Directory.GetDirectories(source))
            {
                CopyDirectory(dir, Path.Combine(dest, Path.GetFileName(dir)));
            }
        }

        private static void PruneOldBackups(string backupRoot, int keepCount)
        {
            try
            {
                if (!Directory.Exists(backupRoot)) return;
                string[] dirs = Directory.GetDirectories(backupRoot, "backup-*");
                if (dirs.Length <= keepCount) return;
                Array.Sort(dirs, StringComparer.OrdinalIgnoreCase);
                for (int i = 0; i < dirs.Length - keepCount; i++)
                {
                    try { Directory.Delete(dirs[i], true); } catch { }
                }
            }
            catch { }
        }

        private static void EnsureMpvFontDirs(string mpvConfPath)
        {
            try
            {
                if (!File.Exists(mpvConfPath)) return;
                string content = File.ReadAllText(mpvConfPath, Encoding.UTF8);
                StringBuilder append = new StringBuilder();
                if (!Regex.IsMatch(content, @"(?m)^\s*osd-fonts-dir\s*="))
                    append.AppendLine("osd-fonts-dir=~~/fonts");
                if (!Regex.IsMatch(content, @"(?m)^\s*sub-fonts-dir\s*="))
                    append.AppendLine("sub-fonts-dir=~~/fonts");
                if (append.Length > 0)
                {
                    if (!content.EndsWith("\n")) content += Environment.NewLine;
                    File.WriteAllText(mpvConfPath, content + append.ToString(), new UTF8Encoding(false));
                }
            }
            catch { }
        }

        private static void CreateShortcut(string shortcutPath, string targetPath, string workingDir, string iconPath)
        {
            Type shellType = Type.GetTypeFromProgID("WScript.Shell");
            if (shellType == null) return;
            object shell = Activator.CreateInstance(shellType);
            object shortcut = shellType.InvokeMember("CreateShortcut", BindingFlags.InvokeMethod, null, shell, new object[] { shortcutPath });
            Type scType = shortcut.GetType();
            scType.InvokeMember("TargetPath", BindingFlags.SetProperty, null, shortcut, new object[] { targetPath });
            scType.InvokeMember("WorkingDirectory", BindingFlags.SetProperty, null, shortcut, new object[] { workingDir });
            scType.InvokeMember("Description", BindingFlags.SetProperty, null, shortcut, new object[] { "KAIRO Media Player (mpv)" });
            if (!string.IsNullOrEmpty(iconPath) && File.Exists(iconPath))
                scType.InvokeMember("IconLocation", BindingFlags.SetProperty, null, shortcut, new object[] { iconPath + ",0" });
            scType.InvokeMember("Save", BindingFlags.InvokeMethod, null, shortcut, null);
        }

        private static string EscapeJson(string s)
        {
            return (s ?? "").Replace("\\", "\\\\").Replace("\"", "\\\"");
        }

        public static string Run(InstallOptions opts, Action<int, string> report)
        {
            string exePath = Assembly.GetExecutingAssembly().Location;
            string binDir = opts.InstallBinaries && !string.IsNullOrEmpty(opts.InstallDir)
                ? Path.Combine(opts.InstallDir, "bin")
                : null;

            if (opts.CloseRunningInstances)
            {
                CloseRunningKairoProcesses(binDir, report);
            }

            if (opts.InstallBinaries)
            {
                Directory.CreateDirectory(opts.InstallDir);
                Directory.CreateDirectory(binDir);
            }

            report(5, "Backing up previous KAIRO / mpv files...");
            if (Directory.Exists(opts.MpvConfigDir))
            {
                string backupRoot = Path.Combine(opts.MpvConfigDir, "kairo-update-backups");
                string stamp = DateTime.Now.ToString("yyyyMMdd-HHmmss");
                string backupDir = Path.Combine(backupRoot, "backup-" + stamp);
                bool createdBackup = false;
                string[] items = new[] { "mpv.conf", "input.conf", "scripts", @"kairo-modules\r6.5-system" };
                foreach (string item in items)
                {
                    string src = Path.Combine(opts.MpvConfigDir, item);
                    string dst = Path.Combine(backupDir, item);
                    if (File.Exists(src))
                    {
                        if (!createdBackup) { Directory.CreateDirectory(backupDir); createdBackup = true; }
                        string dstParent = Path.GetDirectoryName(dst);
                        if (!string.IsNullOrEmpty(dstParent)) Directory.CreateDirectory(dstParent);
                        File.Copy(src, dst, true);
                    }
                    else if (Directory.Exists(src))
                    {
                        if (!createdBackup) { Directory.CreateDirectory(backupDir); createdBackup = true; }
                        CopyDirectory(src, dst);
                    }
                }
                PruneOldBackups(backupRoot, 3);

                string activeModuleDir = Path.Combine(opts.MpvConfigDir, "kairo-modules", "r6.5-system");
                if (Directory.Exists(activeModuleDir))
                {
                    try { Directory.Delete(activeModuleDir, true); } catch { }
                }
            }
            else
            {
                Directory.CreateDirectory(opts.MpvConfigDir);
            }

            report(9, opts.IsUpdateMode
                ? "Updating KAIRO R6.5 Studio modules and assets..."
                : "Extracting bundled mpv, yt-dlp, Deno, and KAIRO R6.5...");

            long totalExtractedBytes = 0;
            bool skipMpvConf = opts.KeepExistingConfigs && File.Exists(Path.Combine(opts.MpvConfigDir, "mpv.conf"));
            bool skipInputConf = opts.KeepExistingConfigs && File.Exists(Path.Combine(opts.MpvConfigDir, "input.conf"));

            using (FileStream fs = new FileStream(exePath, FileMode.Open, FileAccess.Read, FileShare.Read))
            {
                if (fs.Length < 24) throw new InvalidOperationException("Installer payload is missing or corrupted.");
                fs.Seek(fs.Length - 24, SeekOrigin.Begin);
                byte[] trailer = new byte[24];
                fs.Read(trailer, 0, 24);
                string magic = Encoding.ASCII.GetString(trailer, 16, 8);
                if (magic != "KAIROSFX") throw new InvalidOperationException("Installer payload signature mismatch.");
                long payloadOffset = BitConverter.ToInt64(trailer, 0);
                long payloadLength = BitConverter.ToInt64(trailer, 8);
                if (payloadOffset <= 0 || payloadLength <= 0 || payloadOffset + payloadLength + 24 > fs.Length)
                    throw new InvalidOperationException("Installer payload bounds are invalid.");
                using (SliceStream slice = new SliceStream(fs, payloadOffset, payloadLength))
                using (ZipArchive archive = new ZipArchive(slice, ZipArchiveMode.Read))
                {
                    int total = archive.Entries.Count;
                    int index = 0;
                    foreach (ZipArchiveEntry entry in archive.Entries)
                    {
                        index++;
                        string rel = entry.FullName.Replace('\\', '/');
                        if (string.IsNullOrEmpty(rel) || rel.EndsWith("/")) continue;

                        string target = null;
                        if (rel.StartsWith("mpv/", StringComparison.OrdinalIgnoreCase))
                        {
                            if (!opts.InstallBinaries) continue;
                            target = Path.Combine(binDir, rel.Substring(4).Replace('/', '\\'));
                        }
                        else if (rel.StartsWith("bin/", StringComparison.OrdinalIgnoreCase))
                        {
                            if (!opts.InstallBinaries) continue;
                            target = Path.Combine(binDir, rel.Substring(4).Replace('/', '\\'));
                        }
                        else if (rel.StartsWith("config/", StringComparison.OrdinalIgnoreCase))
                        {
                            string sub = rel.Substring(7);
                            if (skipMpvConf && string.Equals(sub, "mpv.conf", StringComparison.OrdinalIgnoreCase)) continue;
                            if (skipInputConf && string.Equals(sub, "input.conf", StringComparison.OrdinalIgnoreCase)) continue;
                            target = Path.Combine(opts.MpvConfigDir, sub.Replace('/', '\\'));
                        }
                        else if (rel.Equals("Uninstall-KAIRO.exe", StringComparison.OrdinalIgnoreCase))
                        {
                            if (!opts.InstallBinaries) continue;
                            target = Path.Combine(opts.InstallDir, "Uninstall-KAIRO.exe");
                        }

                        if (target == null) continue;
                        string parent = Path.GetDirectoryName(target);
                        if (!string.IsNullOrEmpty(parent)) Directory.CreateDirectory(parent);
                        entry.ExtractToFile(target, true);
                        totalExtractedBytes += entry.Length;

                        if (index % 8 == 0 || index == total || entry.Length > 2000000)
                        {
                            int pct = 10 + (int)((index * 72.0) / Math.Max(1, total));
                            report(pct, (opts.IsUpdateMode ? "Updating: " : "Extracting: ") + Path.GetFileName(target));
                        }
                    }
                }
            }

            if (skipMpvConf)
            {
                EnsureMpvFontDirs(Path.Combine(opts.MpvConfigDir, "mpv.conf"));
            }

            Directory.CreateDirectory(Path.Combine(opts.MpvConfigDir, "screenshots"));
            Directory.CreateDirectory(Path.Combine(opts.MpvConfigDir, "kairo-cache"));

            string mpvExe = opts.InstallBinaries
                ? Path.Combine(binDir, "mpv.exe")
                : (!string.IsNullOrEmpty(opts.FallbackMpvExe) ? opts.FallbackMpvExe : "mpv.exe");

            string runtimePath = Path.Combine(opts.MpvConfigDir, "kairo-runtime.json");
            string runtimeJson = "{\"version\":\"0.6.5\",\"mpv\":\"" + EscapeJson(mpvExe) + "\"}";
            File.WriteAllText(runtimePath, runtimeJson, new UTF8Encoding(false));

            if (opts.InstallFonts)
            {
                report(86, "Installing KAIRO studio typefaces...");
                string fontSrc = Path.Combine(opts.MpvConfigDir, "fonts");
                string userFontDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Microsoft", "Windows", "Fonts");
                Dictionary<string, string> fontNames = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase)
                {
                    { "MPLUS1p-Light.ttf", "M PLUS 1p Light (TrueType)" },
                    { "MPLUS1p-Regular.ttf", "M PLUS 1p Regular (TrueType)" },
                    { "MPLUS1p-Thin.ttf", "M PLUS 1p Thin (TrueType)" },
                    { "MPLUS1p-Medium.ttf", "M PLUS 1p Medium (TrueType)" },
                    { "ZenKakuGothicNew-Black.ttf", "Zen Kaku Gothic New Black (TrueType)" },
                    { "ZenKakuGothicNew-Bold.ttf", "Zen Kaku Gothic New Bold (TrueType)" },
                    { "ZenKakuGothicNew-Light.ttf", "Zen Kaku Gothic New Light (TrueType)" },
                    { "ZenKakuGothicNew-Medium.ttf", "Zen Kaku Gothic New Medium (TrueType)" },
                    { "ZenKakuGothicNew-Regular.ttf", "Zen Kaku Gothic New Regular (TrueType)" },
                    { "D-DIN.ttf", "D-DIN (TrueType)" },
                    { "D-DIN-Bold.ttf", "D-DIN Bold (TrueType)" },
                    { "D-DIN-Italic.ttf", "D-DIN Italic (TrueType)" },
                    { "D-DINCondensed.ttf", "D-DIN Condensed (TrueType)" },
                    { "D-DINCondensed-Bold.ttf", "D-DIN Condensed Bold (TrueType)" },
                    { "D-DINExp.ttf", "D-DIN Exp (TrueType)" },
                    { "D-DINExp-Bold.ttf", "D-DIN Exp Bold (TrueType)" },
                    { "D-DINExp-Italic.ttf", "D-DIN Exp Italic (TrueType)" },
                    { "IBMPlexSans-Regular.ttf", "IBM Plex Sans (TrueType)" },
                    { "IBMPlexSans-Bold.ttf", "IBM Plex Sans Bold (TrueType)" },
                    { "IBMPlexSans-BoldItalic.ttf", "IBM Plex Sans Bold Italic (TrueType)" },
                    { "IBMPlexSans-Italic.ttf", "IBM Plex Sans Italic (TrueType)" },
                    { "IBMPlexSans-Light.ttf", "IBM Plex Sans Light (TrueType)" },
                    { "IBMPlexSans-LightItalic.ttf", "IBM Plex Sans Light Italic (TrueType)" },
                    { "IBMPlexSans-ExtraLight.ttf", "IBM Plex Sans ExtLt (TrueType)" },
                    { "IBMPlexSans-ExtraLightItalic.ttf", "IBM Plex Sans ExtLt Italic (TrueType)" },
                    { "IBMPlexSans-Medium.ttf", "IBM Plex Sans Medm (TrueType)" },
                    { "IBMPlexSans-MediumItalic.ttf", "IBM Plex Sans Medm Italic (TrueType)" },
                    { "IBMPlexSans-SemiBold.ttf", "IBM Plex Sans SmBld (TrueType)" },
                    { "IBMPlexSans-SemiBoldItalic.ttf", "IBM Plex Sans SmBld Italic (TrueType)" },
                    { "IBMPlexSans-Text.ttf", "IBM Plex Sans Text (TrueType)" },
                    { "IBMPlexSans-TextItalic.ttf", "IBM Plex Sans Text Italic (TrueType)" },
                    { "IBMPlexSans-Thin.ttf", "IBM Plex Sans Thin (TrueType)" },
                    { "IBMPlexSans-ThinItalic.ttf", "IBM Plex Sans Thin Italic (TrueType)" }
                };
                if (Directory.Exists(fontSrc))
                {
                    Directory.CreateDirectory(userFontDir);
                    using (RegistryKey fontKey = Registry.CurrentUser.CreateSubKey(@"Software\Microsoft\Windows NT\CurrentVersion\Fonts"))
                    {
                        foreach (string file in Directory.GetFiles(fontSrc))
                        {
                            string ext = Path.GetExtension(file).ToLowerInvariant();
                            if (ext != ".ttf" && ext != ".otf") continue;
                            string fileName = Path.GetFileName(file);
                            string destFont = Path.Combine(userFontDir, fileName);
                            string regName;
                            if (!fontNames.TryGetValue(fileName, out regName))
                                regName = Path.GetFileNameWithoutExtension(file) + " (TrueType)";
                            try
                            {
                                File.Copy(file, destFont, true);
                                if (fontKey != null) fontKey.SetValue(regName, destFont, RegistryValueKind.String);
                                NativeMethods.AddFontResourceW(destFont);
                            }
                            catch { }
                        }
                    }
                    try
                    {
                        UIntPtr fontRes;
                        NativeMethods.SendMessageTimeout((IntPtr)0xffff, 0x001D, UIntPtr.Zero, null, 2, 2000, out fontRes);
                    }
                    catch { }
                }
            }

            if (opts.InstallBinaries && opts.AddToPath && !string.IsNullOrEmpty(binDir))
            {
                report(91, "Updating User PATH for mpv, yt-dlp, and Deno...");
                string userPath = Environment.GetEnvironmentVariable("Path", EnvironmentVariableTarget.User) ?? "";
                string[] parts = userPath.Split(new[] { ';' }, StringSplitOptions.RemoveEmptyEntries);
                string normTarget = binDir.TrimEnd('\\').ToLowerInvariant();
                bool found = false;
                foreach (string p in parts)
                {
                    if (p.Trim().TrimEnd('\\').ToLowerInvariant() == normTarget) { found = true; break; }
                }
                if (!found)
                {
                    List<string> updated = new List<string>();
                    updated.Add(binDir);
                    updated.AddRange(parts);
                    Environment.SetEnvironmentVariable("Path", string.Join(";", updated.ToArray()), EnvironmentVariableTarget.User);
                }
                UIntPtr res;
                NativeMethods.SendMessageTimeout((IntPtr)0xffff, 0x001A, UIntPtr.Zero, "Environment", 2, 2000, out res);
            }

            string iconFile = Path.Combine(opts.MpvConfigDir, "kairo.ico");
            string scTarget = mpvExe;
            string scWorkDir = (!string.IsNullOrEmpty(scTarget) && Path.IsPathRooted(scTarget))
                ? Path.GetDirectoryName(scTarget)
                : opts.InstallDir;

            if (opts.CreateStartMenuShortcut && !string.IsNullOrEmpty(scTarget) && File.Exists(scTarget))
            {
                report(94, "Updating Start Menu shortcut...");
                string startLnk = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Programs), "KAIRO Media Player.lnk");
                CreateShortcut(startLnk, scTarget, scWorkDir, iconFile);
            }
            if (opts.CreateDesktopShortcut && !string.IsNullOrEmpty(scTarget) && File.Exists(scTarget))
            {
                report(96, "Updating Desktop shortcut...");
                string deskLnk = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory), "KAIRO Media Player.lnk");
                CreateShortcut(deskLnk, scTarget, scWorkDir, iconFile);
            }

            if (opts.InstallBinaries && opts.RegisterUninstall && !string.IsNullOrEmpty(opts.InstallDir))
            {
                report(98, "Registering KAIRO in Windows Installed Apps...");
                string uninstExe = Path.Combine(opts.InstallDir, "Uninstall-KAIRO.exe");
                using (RegistryKey key = Registry.CurrentUser.CreateSubKey(@"Software\Microsoft\Windows\CurrentVersion\Uninstall\KAIROMediaPlayer"))
                {
                    if (key != null)
                    {
                        key.SetValue("DisplayName", "KAIRO Media Player", RegistryValueKind.String);
                        key.SetValue("DisplayVersion", TargetVersion, RegistryValueKind.String);
                        key.SetValue("Publisher", "KAIRO", RegistryValueKind.String);
                        key.SetValue("InstallLocation", opts.InstallDir, RegistryValueKind.String);
                        if (File.Exists(iconFile)) key.SetValue("DisplayIcon", iconFile, RegistryValueKind.String);
                        if (File.Exists(uninstExe))
                        {
                            key.SetValue("UninstallString", "\"" + uninstExe + "\"", RegistryValueKind.String);
                            key.SetValue("QuietUninstallString", "\"" + uninstExe + "\" /S", RegistryValueKind.String);
                        }
                        key.SetValue("EstimatedSize", (int)Math.Max(1, totalExtractedBytes / 1024), RegistryValueKind.DWord);
                        key.SetValue("NoModify", 1, RegistryValueKind.DWord);
                        key.SetValue("NoRepair", 1, RegistryValueKind.DWord);
                    }
                }
            }

            return mpvExe;
        }
    }

    static class Program
    {
        [STAThread]
        static int Main(string[] args)
        {
            bool silent = false;
            bool forceUpdate = false;
            foreach (string a in args)
            {
                if (a.StartsWith("--verify-extract=", StringComparison.OrdinalIgnoreCase))
                {
                    string root = a.Substring("--verify-extract=".Length).Trim('"');
                    InstallOptions opts = new InstallOptions
                    {
                        IsUpdateMode = false,
                        InstallDir = Path.Combine(root, "app"),
                        MpvConfigDir = Path.Combine(root, "mpv"),
                        InstallBinaries = true,
                        KeepExistingConfigs = false,
                        AddToPath = false,
                        InstallFonts = false,
                        CreateDesktopShortcut = false,
                        CreateStartMenuShortcut = false,
                        RegisterUninstall = false,
                        CloseRunningInstances = false
                    };
                    InstallerEngine.Run(opts, delegate(int pct, string msg) { });
                    return 0;
                }
                if (a.StartsWith("--verify-update=", StringComparison.OrdinalIgnoreCase))
                {
                    string root = a.Substring("--verify-update=".Length).Trim('"');
                    string cfg = Path.Combine(root, "mpv");
                    ExistingInstallInfo det = InstallerEngine.DetectExisting(cfg);
                    InstallOptions opts = new InstallOptions
                    {
                        IsUpdateMode = true,
                        InstallDir = Path.Combine(root, "app"),
                        MpvConfigDir = cfg,
                        FallbackMpvExe = det.ExistingMpvExe,
                        InstallBinaries = false,
                        KeepExistingConfigs = true,
                        AddToPath = false,
                        InstallFonts = false,
                        CreateDesktopShortcut = false,
                        CreateStartMenuShortcut = false,
                        RegisterUninstall = false,
                        CloseRunningInstances = false
                    };
                    InstallerEngine.Run(opts, delegate(int pct, string msg) { });
                    return 0;
                }
                if (string.Equals(a, "--silent", StringComparison.OrdinalIgnoreCase) || string.Equals(a, "/S", StringComparison.OrdinalIgnoreCase))
                    silent = true;
                if (string.Equals(a, "--update", StringComparison.OrdinalIgnoreCase) || string.Equals(a, "/update", StringComparison.OrdinalIgnoreCase))
                    forceUpdate = true;
            }

            if (silent)
            {
                string cfg = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "mpv");
                ExistingInstallInfo det = InstallerEngine.DetectExisting(cfg);
                bool update = forceUpdate || det.IsInstalled;
                InstallOptions opts = new InstallOptions
                {
                    IsUpdateMode = update,
                    InstallDir = det.InstallDir,
                    MpvConfigDir = cfg,
                    FallbackMpvExe = det.ExistingMpvExe,
                    InstallBinaries = true,
                    KeepExistingConfigs = update && det.HasExistingMpvConf,
                    AddToPath = true,
                    InstallFonts = true,
                    CreateDesktopShortcut = update ? det.HasDesktopShortcut : true,
                    CreateStartMenuShortcut = update ? det.HasStartMenuShortcut : true,
                    RegisterUninstall = true,
                    CloseRunningInstances = true
                };
                InstallerEngine.Run(opts, delegate(int pct, string msg) { });
                return 0;
            }

            try { NativeMethods.SetProcessDPIAware(); } catch { }
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            Application.Run(new SetupForm());
            return 0;
        }
    }
}
