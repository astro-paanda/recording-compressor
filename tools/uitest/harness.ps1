# ------------------------------------------------------------------ UI test harness (test builds only; see make_test_build.py)
# Draws the real window off screen in every state, at every size and display scale, and checks its text.
$uiCode = @'
using System; using System.Collections.Generic; using System.IO; using System.Reflection; using System.Runtime.InteropServices;
using System.Windows; using System.Windows.Controls; using System.Windows.Controls.Primitives; using System.Windows.Media; using System.Windows.Media.Imaging;
public static class Ui {
    [DllImport("shcore.dll")] static extern int GetProcessDpiAwareness(IntPtr p, out int a);
    public static int Awareness() { int a; GetProcessDpiAwareness(IntPtr.Zero, out a); return a; }
    public static void Snap(FrameworkElement el, double scale, string path) {
        int w = (int)Math.Ceiling(el.ActualWidth * scale), h = (int)Math.Ceiling(el.ActualHeight * scale);
        var rt = new RenderTargetBitmap(w, h, 96 * scale, 96 * scale, PixelFormats.Pbgra32);
        rt.Render(el);
        var enc = new PngBitmapEncoder(); enc.Frames.Add(BitmapFrame.Create(rt));
        using (var f = File.Create(path)) enc.Save(f);
    }
    static void Walk(DependencyObject o, List<TextBlock> list) {
        var ue = o as UIElement; if (ue != null && (ue.Visibility != Visibility.Visible || ue.Opacity == 0)) return;
        var tb = o as TextBlock; if (tb != null && tb.Text.Length > 0 && tb.ActualWidth > 0) list.Add(tb);
        int n = VisualTreeHelper.GetChildrenCount(o); for (int i = 0; i < n; i++) Walk(VisualTreeHelper.GetChild(o, i), list);
    }
    static bool Under(DependencyObject c, DependencyObject p) { while (c != null) { if (c == p) return true; c = VisualTreeHelper.GetParent(c); } return false; }
    static ScrollViewer Scroll(DependencyObject c) { while (c != null) { var s = c as ScrollViewer; if (s != null) return s; c = VisualTreeHelper.GetParent(c); } return null; }
    static string Tip(DependencyObject c) { while (c != null) { var f = c as FrameworkElement; if (f != null && f.ToolTip != null) return f.ToolTip.ToString(); c = VisualTreeHelper.GetParent(c); } return null; }
    static double Natural(TextBlock t) {
        var c = new TextBlock { Text = t.Text, FontFamily = t.FontFamily, FontSize = t.FontSize, FontWeight = t.FontWeight };
        c.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity)); return c.DesiredSize.Width;
    }
    static string Cut(string s) { return s.Length > 48 ? s.Substring(0, 45) + "..." : s; }
    public static List<string> Audit(FrameworkElement root, FrameworkElement dock) {
        var r = new List<string>(); var all = new List<TextBlock>(); Walk(root, all);
        var vis = new List<KeyValuePair<TextBlock, Rect>>(); var full = new Rect(0, 0, root.ActualWidth, root.ActualHeight);
        Rect dk = dock == null ? Rect.Empty : dock.TransformToAncestor(root).TransformBounds(new Rect(dock.RenderSize));
        foreach (var t in all) {
            var b = t.TransformToAncestor(root).TransformBounds(new Rect(t.RenderSize)); var see = b;
            var sv = Scroll(t); if (sv != null) { var sb = sv.TransformToAncestor(root).TransformBounds(new Rect(sv.RenderSize)); see.Intersect(sb); } else see.Intersect(full);
            if (see.IsEmpty || see.Height < 3) continue;
            vis.Add(new KeyValuePair<TextBlock, Rect>(t, see));
            if (b.Left < -0.5 || b.Right > root.ActualWidth + 0.5) r.Add("SPILL    \"" + Cut(t.Text) + "\" runs past the window (" + (int)b.Left + ".." + (int)b.Right + " of " + (int)root.ActualWidth + ")");
            double nat = Natural(t);
            if (t.TextWrapping == TextWrapping.NoWrap && nat > t.ActualWidth + 1) {
                if (t.TextTrimming == TextTrimming.None) r.Add("CLIPPED  \"" + Cut(t.Text) + "\" needs " + (int)nat + ", has " + (int)t.ActualWidth);
                else { var tip = Tip(t); r.Add((tip != null && tip.Contains(t.Text) ? "ellipsis" : "NO-TIP  ") + " \"" + Cut(t.Text) + "\" needs " + (int)nat + ", has " + (int)t.ActualWidth); }
            } else if (LayoutInformation.GetLayoutClip(t) != null) r.Add("CLIPPED  \"" + Cut(t.Text) + "\" cut by its container");
            if (dock != null && !Under(t, dock)) { var x = see; x.Intersect(dk); if (!x.IsEmpty && x.Height > 1 && x.Width > 1) r.Add("COVERED  \"" + Cut(t.Text) + "\" is under the bottom bar"); }
        }
        for (int i = 0; i < vis.Count; i++) for (int j = i + 1; j < vis.Count; j++) {
            if (dock != null && Under(vis[i].Key, dock) != Under(vis[j].Key, dock)) continue;
            var x = vis[i].Value; x.Intersect(vis[j].Value);
            if (!x.IsEmpty && x.Width > 1 && x.Height > 1) r.Add("OVERLAP  \"" + Cut(vis[i].Key.Text) + "\" with \"" + Cut(vis[j].Key.Text) + "\"");
        }
        return r;
    }
    public static void Force(UIElement e, string state, bool on) {
        string f = state == "hover" ? "IsMouseOverPropertyKey" : state == "pressed" ? "IsPressedPropertyKey" : "IsKeyboardFocusedPropertyKey";
        for (Type t = e.GetType(); t != null; t = t.BaseType) {
            var fi = t.GetField(f, BindingFlags.Static | BindingFlags.NonPublic | BindingFlags.Public);
            if (fi != null) { e.SetValue((DependencyPropertyKey)fi.GetValue(null), on); return; }
        }
    }
}
'@
$uiDll = Join-Path $PSScriptRoot 'Ui.dll'   # built ahead of time when this runs outside Windows PowerShell
if ([IO.File]::Exists($uiDll)) { Add-Type -Path $uiDll } else { Add-Type -ReferencedAssemblies PresentationFramework, PresentationCore, WindowsBase, System.Xaml, System.Xml -TypeDefinition $uiCode }

$shots = Join-Path ([IO.Path]::GetDirectoryName($script:exePath)) 'shots'
[void][IO.Directory]::CreateDirectory($shots)
foreach ($old in [IO.Directory]::GetFiles($shots)) { try { [IO.File]::Delete($old) } catch { } }
$script:rep = New-Object Text.StringBuilder
function Say([string]$s) { [void]$script:rep.AppendLine($s); [IO.File]::WriteAllText((Join-Path $shots 'report.txt'), $script:rep.ToString()) }
function Pump { $window.UpdateLayout(); $window.Dispatcher.Invoke([Action]{ }, [Windows.Threading.DispatcherPriority]::ApplicationIdle) }

function New-Row([string]$name, [string]$state, [string]$status, $tone, [double]$prog, [string]$detail, [double]$dur = 100) {
    $it = New-Object RC.QueueItem
    $it.Name = $name; $it.Path = 'test:' + $name + [guid]::NewGuid(); $it.Probed = $true; $it.Detail = $detail; $it.BaseDetail = $detail; $it.Duration = $dur; $it.Size = 3100000000
    Set-State $it $state $status $tone; $it.Progress = $prog
    $script:items.Add($it); return $it
}
function Reset-All {
    $script:items.Clear(); $script:selected = $null; $script:savedBytes = [long]0; $script:running = $false; $script:jobs.Clear(); $script:test = $null
    $ui.Banner.Visibility = 'Collapsed'; $ui.UpdateBanner.Visibility = 'Collapsed'; $ui.BtnInstall.IsEnabled = $true
    $script:ffmpeg = 'test'; $script:ffprobe = 'test'; $script:hwReady = $true
    Set-AdvOpen $false; $script:cfg.OutDir = ''; $script:cfg.WatchDir = ''; Update-OutText; Update-WatchUi
    $ui.RbOutNext.IsChecked = $true; $ui.RbPBal.IsChecked = $true; $ui.Scroller.ScrollToTop()
}
$LONG  = 'Race night - big crash but the truck flips eleven times and we still somehow finish in first place (raw, everyone talking at once) 2026-12-20 21-44-03.mkv'
$NOSP  = 'Replay_2026-12-20_21-44-03_RacingGame_SquadSession_FullUncutRecording_TrackSplit_Discord_Game_Mic_Music_Final_FINAL_v3.mkv'
$WORLD = [string][char]0x30EC + [char]0x30FC + [char]0x30B9 + ' ' + [char]0x0413 + [char]0x043E + [char]0x043D + [char]0x043A + [char]0x0430 + ' - ' + [char]::ConvertFromUtf32(0x1F602) + ' chance crashes.mp4'
$gap = if ($ui.Dock) { ' ' } else { '  ' }   # versions before 2.2 used double spaces
$dot = $gap + [char]0xB7 + $gap; $arr = $gap + [char]0x2192 + $gap
function Fill-Queued {
    [void](New-Row 'Race night - lap three.mp4' 'Waiting' 'Queued' $C_WAIT 0 "2.89 GB${dot}1:17${dot}6 audio tracks")
    [void](New-Row 'Squad - new car.mp4' 'Waiting' 'Queued' $C_WAIT 0 "3.54 GB${dot}1:34${dot}6 audio tracks")
    [void](New-Row 'Squad - driving lesson.mp4' 'Waiting' 'Queued' $C_WAIT 0 "1.10 GB${dot}0:29${dot}1 audio track")
    [void](New-Row 'Race night - ramp jump.mp4' 'Waiting' 'Queued' $C_WAIT 0 "2.78 GB${dot}1:14${dot}6 audio tracks")
}
function Fill-Mixed {
    [void](New-Row 'Race night - big crash.mp4' 'Done' '71% smaller' $C_DONE 100 "4.81 GB${arr}1.40 GB${dot}6 audio tracks kept")
    $r = New-Row 'Race night - lap three.mp4' 'Running' '47%' $C_RUN 47 "3.4x speed${dot}about 1:20 left${dot}2.89 GB${dot}1:17${dot}6 audio tracks"
    [void](New-Row 'Squad - new car.mp4' 'Waiting' 'Queued' $C_WAIT 0 "3.54 GB${dot}1:34${dot}6 audio tracks")
    [void](New-Row 'Broken clip.mkv' 'Failed' 'Check failed' $C_FAIL 0 "Result had 0 of 5 audio tracks, length off by 0s. Discarded${dot}double-click for the log")
    [void](New-Row 'Race night - ramp jump.mp4' 'Skipped' 'Already done' $C_SKIP 100 'Already compressed: D:\Videos\Clips\Racing\Compressed\Race night - ramp jump.mp4')
    [void](New-Row 'Squad - driving lesson.mp4' 'Stopped' 'Stopped' $C_WAIT 0 "1.10 GB${dot}0:29${dot}6 audio tracks")
    $r.Selected = $true; $script:selected = $r; return $r
}
function Fill-Stress {
    [void](New-Row $LONG 'Running' '100%' $C_RUN 99.6 "128.4x speed${dot}about 10:22:41 left${dot}1284.73 GB${dot}23:59:59${dot}24 audio tracks" 86399)
    [void](New-Row $NOSP 'Done' '100% smaller' $C_DONE 100 "1284.73 GB${arr}214.06 GB${dot}24 audio tracks kept (as AAC)")
    [void](New-Row $WORLD 'Failed' 'Check failed' $C_FAIL 0 "FFmpeg: [hevc_nvenc @ 000001f2a4c0] OpenEncodeSessionEx failed: out of memory (10): (no details) - Conversion failed!${dot}double-click for the log")
    for ($n = 1; $n -le 240; $n++) { [void](New-Row "Clip $n - $(if ($n % 7 -eq 0) { $LONG } else { 'squad funny moments' }).mp4" 'Waiting' 'Queued' $C_WAIT 0 "$($n * 7).41 GB${dot}$($n):07${dot}$($n % 9 + 1) audio tracks" 3600) }
    $script:savedBytes = [long]13421772800000
}
function Go-Running($it) { $script:running = $true; [void]$script:jobs.Add(@{ Item = $it; Time = 47.0; Speed = 3.4 }) }

$states = [ordered]@{
    'empty'       = { }
    'loaded'      = { Fill-Queued }
    'compressing' = { Go-Running (Fill-Mixed); $script:savedBytes = [long]3670016000 }
    'finished'    = { [void](New-Row 'Race night - big crash.mp4' 'Done' '71% smaller' $C_DONE 100 "4.81 GB${arr}1.40 GB${dot}6 audio tracks kept"); [void](New-Row 'Race night - lap three.mp4' 'Done' '68% smaller' $C_DONE 100 "2.89 GB${arr}0.92 GB${dot}6 audio tracks kept"); $script:savedBytes = [long]5780000000 }
    'error'       = { [void](New-Row 'Broken clip.mkv' 'Failed' 'Failed' $C_FAIL 0 "FFmpeg: Could not open encoder before EOF${dot}double-click for the log"); [void](New-Row 'notes.mp4' 'Failed' "Can't read" $C_FAIL 0 "Not a readable video file${dot}0 MB") }
    'settings'    = { Fill-Queued; Set-AdvOpen $true }
    'settings-long' = { Fill-Queued; Set-AdvOpen $true; $script:cfg.OutDir = 'D:\Videos\Clips\Squad\Season 4\Exports\Compressed for editing\Premiere imports'; $ui.RbOutCustom.IsChecked = $true; Update-OutText; $script:cfg.WatchDir = 'D:\Videos\OBS Recordings from the second PC and the capture card'; Update-WatchUi; $ui.QualitySlider.Value = 30 }
    'stress'      = { Fill-Stress; Go-Running $script:items[0] }
    'update'      = { Fill-Queued; $ui.UpdateBanner.Visibility = 'Visible'; $ui.UpdateText.Text = 'Update available: Version 2.2 (you have 2.1.1).' }
    'ffmpeg'      = { $script:ffmpeg = $null; $ui.Banner.Visibility = 'Visible'; $ui.BannerText.Text = "Couldn't start the installer. Open a terminal and run:  winget install Gyan.FFmpeg   then reopen this app." }
    'checking'    = { $script:hwReady = $false }
    'previewing'  = { Fill-Queued; $script:test = @{ Item = $script:items[0]; Proc = $null } }
}
$bw = 0.0; $bh = 0.0
try {
    $script:gpuNames = @('NVIDIA GeForce RTX 5090', 'AMD Radeon(TM) Graphics'); $script:ffmpeg = 'test'
    foreach ($k in $ProbeDefs.Keys) { $script:probes[$k] = ($k -notlike 'qsv*') -and ($k -notlike 'amf_av1*') }
    $defW = $window.Width; $defH = $window.Height; $minW = $window.MinWidth; $minH = $window.MinHeight
    $window.WindowStartupLocation = 'Manual'; $window.Left = -20000; $window.Top = -20000; $window.ShowActivated = $false; $window.ShowInTaskbar = $false
    $window.Show(); Build-Engines; Pump
    $root = $window.Content
    $bw = $window.ActualWidth - $root.ActualWidth; $bh = $window.ActualHeight - $root.ActualHeight
    Say "awareness=$([Ui]::Awareness()) default=${defW}x${defH} min=${minW}x${minH} border=${bw}x${bh} workarea=$([Windows.SystemParameters]::WorkArea)"
    $dock = $ui.BtnStart; if ($ui.Dock) { $dock = $ui.Dock } else { while ($dock -and -not ($dock -is [Windows.Controls.Border] -and $dock.ActualHeight -ge 50)) { $dock = [Windows.Media.VisualTreeHelper]::GetParent($dock) } }
    $sizes = @()
    foreach ($s in 1.0, 1.25, 1.5, 2.0) {
        $sizes += , @("min", $s, $minW, $minH); $sizes += , @("def", $s, [math]::Min($defW, 2560 / $s), [math]::Min($defH, 1400 / $s)); $sizes += , @("max", $s, (2560 / $s + $bw), (1400 / $s))
        if ($defH -gt 1400 / $s) { Say "TOO TALL default window ($defH) is taller than a 1440p screen at $([int]($s*100))% ($([int](1400/$s)))" }
        if ($minH -gt 1400 / $s) { Say "TOO TALL minimum window ($minH) is taller than a 1440p screen at $([int]($s*100))%" }
        if ($minH -gt 1040 / $s) { Say "TOO TALL minimum window ($minH) is taller than a 1080p screen at $([int]($s*100))% ($([int](1040/$s)))" }
    }
    $full = 'empty', 'compressing', 'settings', 'stress'
    foreach ($k in $states.Keys) {
        foreach ($z in $sizes) {
            if ($z[1] -ne 1.0 -and $full -notcontains $k) { continue }
            $window.Width = $z[2]; $window.Height = $z[3]
            Reset-All; & $states[$k]; Update-Ui; Pump
            $tag = "$k-$($z[0])-$([int]($z[1]*100))"
            foreach ($p in ([Ui]::Audit($root, $dock) | Select-Object -Unique)) { Say ("{0,-26} {1}" -f $tag, $p) }
            [Ui]::Snap($root, $z[1], (Join-Path $shots "$tag.png"))
            if ('settings', 'stress' -contains $k -and $z[1] -eq 1.0) {
                $ui.Scroller.ScrollToBottom(); Pump; [Ui]::Snap($root, 1.0, (Join-Path $shots "$tag-end.png"))
                foreach ($p in ([Ui]::Audit($root, $dock) | Select-Object -Unique)) { Say ("{0,-26} {1}" -f "$tag-end", $p) }
            }
        }
    }
    # every kind of control in every state, side by side
    $window.Width = $defW; $window.Height = $defH
    foreach ($st in 'rest', 'hover', 'pressed', 'focus', 'off') {
        Reset-All; Fill-Queued; Set-AdvOpen $true; Update-Ui; Pump
        $els = @($ui.BtnStart, $ui.BtnTest, $ui.BtnUpdates, $ui.BtnWatch, $ui.BtnCustomize, $ui.BtnAddMore, $ui.RbPBest, $ui.RbPBal, $ui.RbFast, $ui.RbBal, $ui.QualitySlider, $ui.EngineList.Children[1])
        foreach ($e in $els) { if ($st -eq 'off') { $e.IsEnabled = $false } elseif ($st -ne 'rest') { [Ui]::Force($e, 'hover', ($st -ne 'focus')); if ($st -ne 'hover') { [Ui]::Force($e, $st, $true) } } }
        Pump; [Ui]::Snap($root, 1.5, (Join-Path $shots "controls-$st.png"))
        foreach ($e in $els) { $e.IsEnabled = $true; foreach ($q in 'hover', 'pressed', 'focus') { [Ui]::Force($e, $q, $false) } }
    }
    # the real keyboard ring, one control at a time (it's drawn on a layer above the page)
    if ($ui.Dock) {
        [Windows.Input.Keyboard].Assembly.GetType('System.Windows.Input.KeyboardNavigation') | Out-Null
        $kn = [Windows.Input.KeyboardNavigation]; $pi = $kn.GetProperty('AlwaysShowFocusVisual', [Reflection.BindingFlags]'Static,NonPublic,Public'); if ($pi) { $pi.SetValue($null, $true) }
        $window.Left = 0; $window.Top = 0; $window.ShowActivated = $true; [void]$window.Activate(); $layer = [Windows.Media.VisualTreeHelper]::GetParent([Windows.Media.VisualTreeHelper]::GetParent($root)); $n = 0
        foreach ($e in $ui.BtnStart, $ui.RbPBest, $ui.RbBal, $ui.BtnUpdates, $ui.QualitySlider, $ui.BtnCustomize) { $ok = $e.Focus(); Pump; $n++; [Ui]::Snap($layer, 1.0, (Join-Path $shots "ring-$n.png")); Say "ring-$n focused=$ok $($e.IsKeyboardFocused)" }
        $window.Left = -20000; $window.Top = -20000
    }
    # tooltips
    $n = 0
    foreach ($e in $ui.BtnTest, $ui.RbPBal) {
        $tt = if ($e.ToolTip -is [Windows.Controls.ToolTip]) { $e.ToolTip } else { $x = New-Object Windows.Controls.ToolTip; $x.Content = $e.ToolTip; $x }
        $tt.Measure((New-Object Windows.Size 2000, 2000)); $tt.Arrange((New-Object Windows.Rect $tt.DesiredSize)); $tt.UpdateLayout(); $n++
        [Ui]::Snap($tt, 2.0, (Join-Path $shots "tooltip-$n.png"))
    }
    # the app's own message windows
    if (Get-Command New-Msg -ErrorAction SilentlyContinue) {
        $msgs = [ordered]@{
            'close'   = @('A video is still compressing. Stop and close?', '', $true)
            'info'    = @('Add a recording first, then click Preview.', '', $false)
            'preview' = @("Playing a split-screen comparison of 20 seconds from the middle of $LONG.`n`nLeft half: original`nRight half: compressed`n`nAt these settings the whole video would be about 1.40 GB (about 71% smaller), video at ~48 Mbps.`n`nPause on fast motion and grass to judge it. If it looks good, click Compress.", 'Preview ready', $false)
            'error'   = @((("The test encode failed.`n`nFFmpeg: " + ('[hevc_nvenc @ 000001f2a4c0] OpenEncodeSessionEx failed: out of memory (10): (no details) ' * 24) + $NOSP)), 'Something went wrong', $false)
        }
        foreach ($k in $msgs.Keys) {
            $d = New-Msg $msgs[$k][0] $msgs[$k][1] $msgs[$k][2]
            $d.WindowStartupLocation = 'Manual'; $d.Left = -20000; $d.Top = -20000; $d.ShowActivated = $false
            $d.Show(); $d.UpdateLayout(); Pump
            foreach ($p in ([Ui]::Audit($d.Content, $null) | Select-Object -Unique)) { Say ("{0,-26} {1}" -f "dialog-$k", $p) }
            [Ui]::Snap($d.Content, 1.5, (Join-Path $shots "dialog-$k.png")); Say "dialog-$k $($d.ActualWidth)x$($d.ActualHeight)"; $d.Close()
        }
    }
    Say 'DONE'
} catch { Say "HARNESS ERROR $_ $($_.InvocationInfo.PositionMessage)" }
try { $window.Hide() } catch { }
#DIALOG#
[Environment]::Exit(0)
