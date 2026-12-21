using System;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Windows.Forms;

[assembly: AssemblyTitle("Shrnk")]
[assembly: AssemblyProduct("Shrnk")]
[assembly: AssemblyDescription("Compresses OBS recordings with your GPU while keeping every audio track")]
[assembly: AssemblyVersion("@VERSION@")]
[assembly: AssemblyFileVersion("@VERSION@")]

static class Program {
    static string LocalAppData { get { return Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData); } }
    static string InstallDir { get { return Path.Combine(LocalAppData, "Programs", "Shrnk"); } }
    static string InstalledExe { get { return Path.Combine(InstallDir, "Shrnk.exe"); } }

    static void Extract(string name, string dest) {
        using (Stream s = Assembly.GetExecutingAssembly().GetManifestResourceStream(name))
        using (FileStream f = File.Create(dest)) { s.CopyTo(f); }
    }

    static Version VersionOf(string exe) {
        try { return new Version(FileVersionInfo.GetVersionInfo(exe).FileVersion); } catch { return null; }
    }

    static void Shortcut(string lnkPath, string target) {
        try {
            Type t = Type.GetTypeFromProgID("WScript.Shell");
            object shell = Activator.CreateInstance(t);
            object lnk = t.InvokeMember("CreateShortcut", BindingFlags.InvokeMethod, null, shell, new object[] { lnkPath });
            Type lt = lnk.GetType();
            lt.InvokeMember("TargetPath", BindingFlags.SetProperty, null, lnk, new object[] { target });
            lt.InvokeMember("WorkingDirectory", BindingFlags.SetProperty, null, lnk, new object[] { Path.GetDirectoryName(target) });
            lt.InvokeMember("IconLocation", BindingFlags.SetProperty, null, lnk, new object[] { target + ",0" });
            lt.InvokeMember("Description", BindingFlags.SetProperty, null, lnk, new object[] { "Shrnk" });
            lt.InvokeMember("Save", BindingFlags.InvokeMethod, null, lnk, null);
        } catch { }
    }

    // Copies this exe to %LOCALAPPDATA%\Programs\Shrnk (if it's newer) and adds shortcuts,
    // so the app always runs from a place that exists and that updates can replace.
    // Returns true when it handed off to the installed copy.
    static bool InstallIfNeeded() {
        string me = Path.GetFullPath(Assembly.GetExecutingAssembly().Location);
        if (string.Equals(me, Path.GetFullPath(InstalledExe), StringComparison.OrdinalIgnoreCase)) return false;
        Version mine = Assembly.GetExecutingAssembly().GetName().Version;
        Version installed = File.Exists(InstalledExe) ? VersionOf(InstalledExe) : null;
        bool firstInstall = installed == null;
        if (installed == null || mine > installed) {
            Directory.CreateDirectory(InstallDir);
            try { File.Copy(me, InstalledExe, true); } catch (IOException) { if (!File.Exists(InstalledExe)) return false; }
        }
        string startMenu = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Programs), "Shrnk.lnk");
        Shortcut(startMenu, InstalledExe);
        if (firstInstall) {
            Shortcut(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory), "Shrnk.lnk"), InstalledExe);
        }
        Process.Start(new ProcessStartInfo(InstalledExe) { UseShellExecute = true, WorkingDirectory = InstallDir });
        return true;
    }

    [DllImport("shell32.dll")] static extern void SHChangeNotify(int eventId, int flags, IntPtr item1, IntPtr item2);

    static object Com(object o, string member, BindingFlags kind, params object[] args) {
        return o.GetType().InvokeMember(member, kind, null, o, args);
    }

    // Windows keeps showing an exe's old icon from its cache after the exe changes. Once per version: give the icon
    // a new file name, point the app's shortcuts (and any desktop shortcut to the app, under its old name too) at it,
    // and ask Windows to refresh its icons.
    static void RefreshIcons() {
        string v = Assembly.GetExecutingAssembly().GetName().Version.ToString();
        string mark = Path.Combine(InstallDir, "icon-version.txt");
        try { if (File.Exists(mark) && File.ReadAllText(mark).Trim() == v) return; } catch { }
        try {
            string ico = Path.Combine(InstallDir, "icon-" + v + ".ico");
            Extract("icon.ico", ico);
            foreach (string old in Directory.GetFiles(InstallDir, "icon-*.ico")) {
                if (!string.Equals(old, ico, StringComparison.OrdinalIgnoreCase)) { try { File.Delete(old); } catch { } }
            }
            Type t = Type.GetTypeFromProgID("WScript.Shell");
            object shell = Activator.CreateInstance(t);
            var links = new System.Collections.Generic.List<string>();
            links.Add(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Programs), "Shrnk.lnk"));
            foreach (Environment.SpecialFolder f in new[] { Environment.SpecialFolder.DesktopDirectory, Environment.SpecialFolder.CommonDesktopDirectory }) {
                try { links.AddRange(Directory.GetFiles(Environment.GetFolderPath(f), "*.lnk")); } catch { }
            }
            foreach (string path in links) {
                if (!File.Exists(path)) continue;
                try {
                    object lnk = t.InvokeMember("CreateShortcut", BindingFlags.InvokeMethod, null, shell, new object[] { path });
                    string target = (string)Com(lnk, "TargetPath", BindingFlags.GetProperty);
                    string tn = string.IsNullOrEmpty(target) ? "" : Path.GetFileName(target);
                    if (!string.Equals(tn, "Shrnk.exe", StringComparison.OrdinalIgnoreCase) && !string.Equals(tn, "RecordingCompressor.exe", StringComparison.OrdinalIgnoreCase)) continue;
                    Com(lnk, "TargetPath", BindingFlags.SetProperty, InstalledExe);
                    Com(lnk, "WorkingDirectory", BindingFlags.SetProperty, InstallDir);
                    Com(lnk, "IconLocation", BindingFlags.SetProperty, ico + ",0");
                    Com(lnk, "Save", BindingFlags.InvokeMethod);
                } catch { }
            }
            // the app used to be called Recording Compressor: rename its desktop shortcut, drop the old Start menu one
            try {
                string desk = Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory);
                string oldDesk = Path.Combine(desk, "Recording Compressor.lnk"), newDesk = Path.Combine(desk, "Shrnk.lnk");
                if (File.Exists(oldDesk)) { if (File.Exists(newDesk)) File.Delete(oldDesk); else File.Move(oldDesk, newDesk); }
                string oldStart = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Programs), "Recording Compressor.lnk");
                if (File.Exists(oldStart)) File.Delete(oldStart);
            } catch { }
            SHChangeNotify(0x08000000, 0, IntPtr.Zero, IntPtr.Zero);   // SHCNE_ASSOCCHANGED: refresh icons everywhere
            try {
                string ie4 = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), "ie4uinit.exe");
                if (File.Exists(ie4)) Process.Start(new ProcessStartInfo(ie4, "-show") { CreateNoWindow = true, UseShellExecute = false });
            } catch { }
            File.WriteAllText(mark, v);
        } catch { }
    }

    [STAThread]
    static void Main() {
        try {
            if (InstallIfNeeded()) return;
            RefreshIcons();

            string dir = Path.Combine(LocalAppData, "Shrnk", "app");
            Directory.CreateDirectory(dir);
            string script = Path.Combine(dir, "Shrnk.ps1");
            Extract("Shrnk.ps1", script);
            Extract("icon.ico", Path.Combine(dir, "icon.ico"));
            string fonts = Path.Combine(dir, "fonts");
            Directory.CreateDirectory(fonts);
            foreach (string name in Assembly.GetExecutingAssembly().GetManifestResourceNames()) {
                if (name.StartsWith("fonts/")) {
                    try { Extract(name, Path.Combine(fonts, name.Substring(6))); } catch (IOException) { /* in use by a running copy: it's the same file */ }
                }
            }

            string ps = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), @"WindowsPowerShell\v1.0\powershell.exe");
            // Everything the script says goes to startup.log, so a failure before the window opens can't be silent
            string log = Path.Combine(LocalAppData, "Shrnk", "startup.log");
            try { File.Delete(log); } catch { }
            ProcessStartInfo psi = new ProcessStartInfo(ps,
                "-NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -Command \"& '" + script.Replace("'", "''") + "' *> '" + log.Replace("'", "''") + "'\"");
            psi.UseShellExecute = false;
            psi.CreateNoWindow = true;
            psi.WorkingDirectory = dir;
            psi.EnvironmentVariables["RC_EXE"] = Assembly.GetExecutingAssembly().Location;
            Process app = Process.Start(psi);
            // If it quits within a few seconds, something went wrong before the window could say so: show it
            if (app.WaitForExit(15000)) {
                string text = "";
                try { text = File.ReadAllText(log).Trim(); } catch { }
                if (app.ExitCode != 0 || text.Length > 0) {
                    if (text.Length > 1500) text = text.Substring(text.Length - 1500);
                    MessageBox.Show("Shrnk closed while starting.\n\n" + (text.Length > 0 ? text : "Exit code " + app.ExitCode) +
                        "\n\nThe full log is at " + log, "Shrnk", MessageBoxButtons.OK, MessageBoxIcon.Error);
                }
            }
        } catch (Exception ex) {
            MessageBox.Show("Shrnk couldn't start:\n\n" + ex.Message, "Shrnk", MessageBoxButtons.OK, MessageBoxIcon.Error);
        }
    }
}
