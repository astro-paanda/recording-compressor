using System;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Windows.Forms;

[assembly: AssemblyTitle("Recording Compressor")]
[assembly: AssemblyProduct("Recording Compressor")]
[assembly: AssemblyDescription("Compresses OBS recordings with NVENC while keeping every audio track")]
[assembly: AssemblyVersion("@VERSION@")]
[assembly: AssemblyFileVersion("@VERSION@")]

static class Program {
    static void Extract(string name, string dest) {
        using (Stream s = Assembly.GetExecutingAssembly().GetManifestResourceStream(name))
        using (FileStream f = File.Create(dest)) { s.CopyTo(f); }
    }

    [STAThread]
    static void Main() {
        try {
            string dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "RecordingCompressor", "app");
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
            ProcessStartInfo psi = new ProcessStartInfo(ps,
                "-NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File \"" + script + "\"");
            psi.UseShellExecute = false;
            psi.CreateNoWindow = true;
            psi.WorkingDirectory = dir;
            psi.EnvironmentVariables["RC_EXE"] = Assembly.GetExecutingAssembly().Location;
            Process.Start(psi);
        } catch (Exception ex) {
            MessageBox.Show("Recording Compressor couldn't start:\n\n" + ex.Message, "Recording Compressor", MessageBoxButtons.OK, MessageBoxIcon.Error);
        }
    }
}
