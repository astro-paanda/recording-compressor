using System;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Windows.Forms;

[assembly: AssemblyTitle("Recording Compressor")]
[assembly: AssemblyProduct("Recording Compressor")]
[assembly: AssemblyDescription("Compresses OBS recordings with your GPU while keeping every audio track")]
[assembly: AssemblyVersion("@VERSION@")]
[assembly: AssemblyFileVersion("@VERSION@")]

static class Program {
    static string LocalAppData { get { return Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData); } }
    static string InstallDir { get { return Path.Combine(LocalAppData, "Programs", "RecordingCompressor"); } }
    static string InstalledExe { get { return Path.Combine(InstallDir, "RecordingCompressor.exe"); } }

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
            lt.InvokeMember("Description", BindingFlags.SetProperty, null, lnk, new object[] { "Recording Compressor" });
            lt.InvokeMember("Save", BindingFlags.InvokeMethod, null, lnk, null);
        } catch { }
    }

    // Copies this exe to %LOCALAPPDATA%\Programs\RecordingCompressor (if it's newer) and adds shortcuts,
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
        string startMenu = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Programs), "Recording Compressor.lnk");
        Shortcut(startMenu, InstalledExe);
        if (firstInstall) {
            Shortcut(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory), "Recording Compressor.lnk"), InstalledExe);
        }
        Process.Start(new ProcessStartInfo(InstalledExe) { UseShellExecute = true, WorkingDirectory = InstallDir });
        return true;
    }

    [STAThread]
    static void Main() {
        try {
            if (InstallIfNeeded()) return;

            string dir = Path.Combine(LocalAppData, "RecordingCompressor", "app");
            Directory.CreateDirectory(dir);
            string script = Path.Combine(dir, "RecordingCompressor.ps1");
            Extract("RecordingCompressor.ps1", script);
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
            string log = Path.Combine(LocalAppData, "RecordingCompressor", "startup.log");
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
                    MessageBox.Show("Recording Compressor closed while starting.\n\n" + (text.Length > 0 ? text : "Exit code " + app.ExitCode) +
                        "\n\nThe full log is at " + log, "Recording Compressor", MessageBoxButtons.OK, MessageBoxIcon.Error);
                }
            }
        } catch (Exception ex) {
            MessageBox.Show("Recording Compressor couldn't start:\n\n" + ex.Message, "Recording Compressor", MessageBoxButtons.OK, MessageBoxIcon.Error);
        }
    }
}
