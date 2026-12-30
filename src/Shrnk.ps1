# Shrnk - a small Windows app that shrinks OBS recordings with your GPU.
# Keeps every audio track (copied bit-for-bit), never touches the originals.

$ErrorActionPreference = 'Stop'

function Show-Error($err) {
    $msg = "$err"
    if ($err.InvocationInfo) { $msg += "`n`n" + $err.InvocationInfo.PositionMessage }
    try { [void](Show-Msg $msg 'Something went wrong') }
    catch { [System.Windows.MessageBox]::Show($msg, 'Shrnk - error', 'OK', 'Error') | Out-Null }
}

function Dark-Title($w) {
    $c = $app.Resources['Bg'].Color
    [RC.Native]::DarkTitleBar((New-Object System.Windows.Interop.WindowInteropHelper $w).Handle, ([int]$c.B -shl 16) -bor ([int]$c.G -shl 8) -bor [int]$c.R)
}

# A message in the app's own look. Answers 'OK', or 'Yes' / 'No' when it asks.
function New-Msg([string]$text, [string]$heading, [bool]$ask) {
    $d = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $dlgXaml))
    $d.Title = 'Shrnk'; $d.Tag = 'No'
    if ($window -and $window.Icon) { $d.Icon = $window.Icon }   # or it shows PowerShell's
    $d.FindName('DText').Text = $text
    if ($heading) { $d.FindName('DTitle').Text = $heading } else { $d.FindName('DTitle').Visibility = 'Collapsed' }
    $yes = $d.FindName('DYes')
    if ($ask) { $yes.Content = 'Yes'; $d.FindName('DNo').Visibility = 'Visible' } else { $yes.IsCancel = $true }
    $yes.Add_Click({ param($s, $e) $w = [System.Windows.Window]::GetWindow($s); $w.Tag = 'Yes'; $w.Close() })
    $d.Add_SourceInitialized({ param($s, $e) Dark-Title $s })
    return $d
}
function Show-Msg([string]$text, [string]$heading = '', [bool]$ask = $false) {
    $d = New-Msg $text $heading $ask
    if ($window -and $window.IsVisible) { $d.Owner = $window } else { $d.WindowStartupLocation = 'CenterScreen' }
    [void]$d.ShowDialog()
    if ($ask) { return [string]$d.Tag } else { return 'OK' }
}

try {

Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
namespace RC {
    public class QueueItem : INotifyPropertyChanged {
        public event PropertyChangedEventHandler PropertyChanged;
        private void Raise(string n) { PropertyChangedEventHandler h = PropertyChanged; if (h != null) h(this, new PropertyChangedEventArgs(n)); }
        private string _name = "";   public string Name        { get { return _name; }   set { _name = value;   Raise("Name"); } }
        private string _detail = ""; public string Detail      { get { return _detail; } set { _detail = value; Raise("Detail"); } }
        private string _status = ""; public string Status      { get { return _status; } set { _status = value; Raise("Status"); } }
        private string _tone = "wait"; public string Tone     { get { return _tone; } set { _tone = value; Raise("Tone"); } }   // wait, run, done, fail or skip: the list's template turns it into colors
        private double _progress;    public double Progress    { get { return _progress; } set { _progress = value; Raise("Progress"); } }
        public string Path = "";
        public string State = "Waiting";
        public bool Probed;
        public double Duration;
        public int AudioTracks;
        public string Alpha = "";   // the pixel format of a transparent video, "unreadable" if FFmpeg can't read its mask, or empty
        public long Size;
        public string BaseDetail = "";
        public string OutPath = "";
        public string LogPath = "";
        private bool _sel; public bool Selected { get { return _sel; } set { _sel = value; Raise("Selected"); } }
    }
    public static class Native {
        [DllImport("dwmapi.dll")] private static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int value, int size);
        [DllImport("kernel32.dll")] private static extern uint SetThreadExecutionState(uint flags);
        public static void DarkTitleBar(IntPtr h, int captionColor) {
            try { int on = 1; DwmSetWindowAttribute(h, 20, ref on, 4); DwmSetWindowAttribute(h, 35, ref captionColor, 4); } catch { }
        }
        // Draw at each screen's own scale instead of letting Windows stretch a picture of the window (blurry text).
        // Has to run before the window code loads.
        [DllImport("user32.dll")] private static extern bool SetProcessDpiAwarenessContext(IntPtr v);
        public static void SharpOnEveryScreen() {
            try { AppContext.SetSwitch("Switch.System.Windows.DoNotScaleForDpiChanges", false); } catch { }
            try { SetProcessDpiAwarenessContext(new IntPtr(-4)); } catch { }
        }
        public static void KeepAwake(bool on) { SetThreadExecutionState(on ? 0x80000001u : 0x80000000u); }
        [DllImport("shell32.dll", CharSet = CharSet.Unicode)] private static extern int SetCurrentProcessExplicitAppUserModelID(string id);
        public static void SetAppId(string id) { try { SetCurrentProcessExplicitAppUserModelID(id); } catch { } }
    }
}
'@

[RC.Native]::SharpOnEveryScreen()
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms, System.IO.Compression, System.IO.Compression.FileSystem

# ------------------------------------------------------------------ the look: Ricochet's (see STYLE.md)
# Every color, text size, corner, height and control state is in this one block. The windows below only use its names.
[xml]$styleXaml = @'
<ResourceDictionary xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
                    xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
                    xmlns:sys="clr-namespace:System;assembly=mscorlib">
  <!-- ============ VALUES (STYLE.md). The only place a color, text size, corner or height is written down. ============ -->
  <SolidColorBrush x:Key="Bg" Color="#0F0F11"/>
  <SolidColorBrush x:Key="Card" Color="#17171A"/>
  <SolidColorBrush x:Key="Card2" Color="#202024"/>
  <SolidColorBrush x:Key="Card3" Color="#2A2A2F"/>
  <SolidColorBrush x:Key="Card4" Color="#34343A"/>
  <SolidColorBrush x:Key="Notice" Color="#232328"/>
  <SolidColorBrush x:Key="Line" Color="#0FFFFFFF"/>
  <SolidColorBrush x:Key="Line2" Color="#17FFFFFF"/>
  <SolidColorBrush x:Key="Line3" Color="#24FFFFFF"/>
  <SolidColorBrush x:Key="Wash" Color="#08FFFFFF"/>
  <SolidColorBrush x:Key="Act" Color="#1AFFFFFF"/>
  <SolidColorBrush x:Key="ActHover" Color="#2EFFFFFF"/>
  <SolidColorBrush x:Key="Text" Color="#ECECF0"/>
  <SolidColorBrush x:Key="Picked" Color="#FFFFFF"/>
  <SolidColorBrush x:Key="Muted" Color="#A1A1AA"/>
  <SolidColorBrush x:Key="Faint" Color="#8B8B94"/>
  <SolidColorBrush x:Key="Off" Color="#55555C"/>
  <SolidColorBrush x:Key="Accent" Color="#4C8DFF"/>
  <SolidColorBrush x:Key="AccentHover" Color="#2F74EE"/>
  <SolidColorBrush x:Key="AccentPress" Color="#2766D6"/>
  <SolidColorBrush x:Key="AccentText" Color="#8FB6FF"/>
  <SolidColorBrush x:Key="AccentSoft" Color="#244C8DFF"/>
  <SolidColorBrush x:Key="Ok" Color="#45D483"/>
  <SolidColorBrush x:Key="OkSoft" Color="#2445D483"/>
  <SolidColorBrush x:Key="Bad" Color="#FF5C5C"/>
  <SolidColorBrush x:Key="BadSoft" Color="#24FF5C5C"/>
  <SolidColorBrush x:Key="Warn" Color="#F0B43C"/>
  <SolidColorBrush x:Key="Clear" Color="Transparent"/>
  <LinearGradientBrush x:Key="FadeOut" StartPoint="0,0" EndPoint="0,1">
    <GradientStop Color="#000F0F11" Offset="0"/><GradientStop Color="#0F0F11" Offset="1"/>
  </LinearGradientBrush>
  <DropShadowEffect x:Key="ShPick" BlurRadius="3" ShadowDepth="1" Direction="270" Opacity="0.45"/>
  <DropShadowEffect x:Key="ShDock" BlurRadius="10" ShadowDepth="2" Direction="270" Opacity="0.35"/>

  <FontFamily x:Key="Sans">Segoe UI</FontFamily>
  <FontFamily x:Key="Mono">Consolas</FontFamily>
  <sys:Double x:Key="FsMeta">11.5</sys:Double>
  <sys:Double x:Key="FsSmall">12</sys:Double>
  <sys:Double x:Key="FsCtl">12.5</sys:Double>
  <sys:Double x:Key="FsBody">13</sys:Double>
  <sys:Double x:Key="FsTitle">14</sys:Double>

  <CornerRadius x:Key="RSurface">12</CornerRadius>
  <CornerRadius x:Key="RControl">8</CornerRadius>
  <CornerRadius x:Key="RInner">6</CornerRadius>
  <CornerRadius x:Key="RMark">4</CornerRadius>
  <CornerRadius x:Key="RBar">2</CornerRadius>

  <GridLength x:Key="HHeaderRow">56</GridLength>
  <sys:Double x:Key="HDock">52</sys:Double>
  <sys:Double x:Key="HDockCtl">36</sys:Double>
  <sys:Double x:Key="HField">34</sys:Double>
  <sys:Double x:Key="HCtl">32</sys:Double>
  <sys:Double x:Key="HSeg">30</sys:Double>
  <sys:Double x:Key="HSmall">28</sys:Double>
  <sys:Double x:Key="HTile">72</sys:Double>
  <sys:Double x:Key="HRow">48</sys:Double>
  <sys:Double x:Key="WPage">960</sys:Double>
  <Thickness x:Key="Hair">1</Thickness>
  <Thickness x:Key="PadCtl">12,0</Thickness>
  <Thickness x:Key="PadCard">16</Thickness>

  <!-- ============ ICONS: Ricochet's set, a 24 grid drawn at 16 with one 1.5 px line, round ends ============ -->
  <Geometry x:Key="IcoPlus">M12,5 V19 M5,12 H19</Geometry>
  <Geometry x:Key="IcoClose">M6.5,6.5 L17.5,17.5 M17.5,6.5 L6.5,17.5</Geometry>
  <Geometry x:Key="IcoPlay">M7.5,5.2 V18.8 A1,1 0 0 0 9,19.7 L20,12.9 A1,1 0 0 0 20,11.1 L9,4.3 A1,1 0 0 0 7.5,5.2 Z</Geometry>
  <Geometry x:Key="IcoTick">M5,12.5 L9.5,17 L19,7.5</Geometry>
  <Geometry x:Key="IcoUpdate">M20,12 A8,8 0 1 1 17.66,6.34 L20,8.7 M20,4 V8.7 H15.3</Geometry>
  <Geometry x:Key="IcoFolder">M3.5,7.5 A2,2 0 0 1 5.5,5.5 H9.5 L11.5,8 H18.5 A2,2 0 0 1 20.5,10 V17 A2,2 0 0 1 18.5,19 H5.5 A2,2 0 0 1 3.5,17 Z</Geometry>
  <Geometry x:Key="IcoDrop">M12,4 V14.5 M7.5,10 L12,14.5 L16.5,10 M4.5,15.5 V17.5 A2,2 0 0 0 6.5,19.5 H17.5 A2,2 0 0 0 19.5,17.5 V15.5</Geometry>
  <Style x:Key="Ico" TargetType="ContentControl">
    <Setter Property="Focusable" Value="False"/>
    <Setter Property="Width" Value="16"/><Setter Property="Height" Value="16"/>
    <Setter Property="VerticalAlignment" Value="Center"/>
    <Setter Property="Template"><Setter.Value>
      <ControlTemplate TargetType="ContentControl">
        <Viewbox><Path Width="24" Height="24" Data="{Binding Tag, RelativeSource={RelativeSource TemplatedParent}}" Stroke="{TemplateBinding Foreground}"
                       StrokeThickness="2.25" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/></Viewbox>
      </ControlTemplate>
    </Setter.Value></Setter>
  </Style>

  <!-- ============ TEXT ============ -->
  <Style x:Key="T" TargetType="TextBlock">
    <Setter Property="FontSize" Value="{StaticResource FsBody}"/>
    <Setter Property="Foreground" Value="{StaticResource Text}"/>
    <Setter Property="VerticalAlignment" Value="Center"/>
    <!-- anything too long for its place ends in an ellipsis, with all of it in a tooltip -->
    <Setter Property="TextTrimming" Value="CharacterEllipsis"/>
    <Setter Property="ToolTip" Value="{Binding Text, RelativeSource={RelativeSource Self}}"/>
  </Style>
  <Style x:Key="TTitle" TargetType="TextBlock" BasedOn="{StaticResource T}"><Setter Property="FontSize" Value="{StaticResource FsTitle}"/><Setter Property="FontWeight" Value="SemiBold"/></Style>
  <Style x:Key="THead" TargetType="TextBlock" BasedOn="{StaticResource T}"><Setter Property="FontWeight" Value="SemiBold"/></Style>
  <Style x:Key="TName" TargetType="TextBlock" BasedOn="{StaticResource T}"><Setter Property="FontWeight" Value="Medium"/></Style>
  <Style x:Key="TNote" TargetType="TextBlock" BasedOn="{StaticResource T}"><Setter Property="FontSize" Value="{StaticResource FsSmall}"/><Setter Property="Foreground" Value="{StaticResource Faint}"/></Style>
  <Style x:Key="TLabel" TargetType="TextBlock" BasedOn="{StaticResource TNote}"><Setter Property="FontWeight" Value="Medium"/></Style>
  <Style x:Key="TMeta" TargetType="TextBlock" BasedOn="{StaticResource TNote}"><Setter Property="FontSize" Value="{StaticResource FsMeta}"/></Style>
  <Style x:Key="TTileName" TargetType="TextBlock" BasedOn="{StaticResource THead}"><Setter Property="Foreground" Value="{Binding Foreground, RelativeSource={RelativeSource AncestorType=RadioButton}}"/><Setter Property="ToolTip" Value="{x:Null}"/></Style>
  <Style x:Key="TTileNote" TargetType="TextBlock" BasedOn="{StaticResource TNote}"><Setter Property="Margin" Value="0,2,0,0"/><Setter Property="TextWrapping" Value="Wrap"/><Setter Property="ToolTip" Value="{x:Null}"/></Style>
  <Style x:Key="TWrap" TargetType="TextBlock" BasedOn="{StaticResource T}"><Setter Property="FontSize" Value="{StaticResource FsCtl}"/><Setter Property="TextTrimming" Value="None"/><Setter Property="TextWrapping" Value="Wrap"/><Setter Property="ToolTip" Value="{x:Null}"/></Style>

  <!-- the keyboard ring: 2 px of space, then 2 px of blue -->
  <Style x:Key="Focus8"><Setter Property="Control.Template"><Setter.Value><ControlTemplate><Rectangle Margin="-3" RadiusX="11" RadiusY="11" StrokeThickness="2" Stroke="{StaticResource Accent}"/></ControlTemplate></Setter.Value></Setter></Style>
  <Style x:Key="Focus6"><Setter Property="Control.Template"><Setter.Value><ControlTemplate><Rectangle Margin="-1" RadiusX="7" RadiusY="7" StrokeThickness="2" Stroke="{StaticResource Accent}"/></ControlTemplate></Setter.Value></Setter></Style>

  <!-- ============ BUTTONS: one drawing; each kind only changes its values ============ -->
  <ControlTemplate x:Key="ButtonTpl" TargetType="Button">
    <Border x:Name="b" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}"
            CornerRadius="{TemplateBinding Border.CornerRadius}" Padding="{TemplateBinding Padding}" RenderTransformOrigin="0.5,0.5" SnapsToDevicePixels="True">
      <ContentPresenter HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}" VerticalAlignment="Center"/>
    </Border>
    <ControlTemplate.Triggers>
      <Trigger Property="IsPressed" Value="True"><Setter TargetName="b" Property="RenderTransform"><Setter.Value><ScaleTransform ScaleX="0.98" ScaleY="0.98"/></Setter.Value></Setter></Trigger>
    </ControlTemplate.Triggers>
  </ControlTemplate>
  <Style x:Key="Btn" TargetType="Button">
    <Setter Property="Template" Value="{StaticResource ButtonTpl}"/>
    <Setter Property="FocusVisualStyle" Value="{StaticResource Focus8}"/>
    <Setter Property="Border.CornerRadius" Value="{StaticResource RControl}"/>
    <Setter Property="Background" Value="{StaticResource Card}"/>
    <Setter Property="BorderBrush" Value="{StaticResource Line}"/>
    <Setter Property="BorderThickness" Value="{StaticResource Hair}"/>
    <Setter Property="Foreground" Value="{StaticResource Text}"/>
    <Setter Property="FontSize" Value="{StaticResource FsCtl}"/>
    <Setter Property="FontWeight" Value="Medium"/>
    <Setter Property="Height" Value="{StaticResource HCtl}"/>
    <Setter Property="Padding" Value="{StaticResource PadCtl}"/>
    <Setter Property="HorizontalContentAlignment" Value="Center"/>
    <Setter Property="Cursor" Value="Hand"/>
    <Style.Triggers>
      <Trigger Property="IsMouseOver" Value="True"><Setter Property="Background" Value="{StaticResource Card2}"/><Setter Property="BorderBrush" Value="{StaticResource Line2}"/></Trigger>
      <Trigger Property="IsPressed" Value="True"><Setter Property="Background" Value="{StaticResource Card3}"/></Trigger>
      <Trigger Property="IsEnabled" Value="False"><Setter Property="Foreground" Value="{StaticResource Off}"/></Trigger>
    </Style.Triggers>
  </Style>
  <Style x:Key="BtnPrimary" TargetType="Button" BasedOn="{StaticResource Btn}">
    <Setter Property="Background" Value="{StaticResource Accent}"/>
    <Setter Property="BorderBrush" Value="{StaticResource Line3}"/>
    <Setter Property="Foreground" Value="{StaticResource Picked}"/>
    <Setter Property="FontWeight" Value="SemiBold"/>
    <Style.Triggers>
      <Trigger Property="IsMouseOver" Value="True"><Setter Property="Background" Value="{StaticResource AccentHover}"/><Setter Property="BorderBrush" Value="{StaticResource Line3}"/></Trigger>
      <Trigger Property="IsPressed" Value="True"><Setter Property="Background" Value="{StaticResource AccentPress}"/></Trigger>
      <Trigger Property="IsEnabled" Value="False"><Setter Property="Background" Value="{StaticResource Card3}"/><Setter Property="BorderBrush" Value="{StaticResource Clear}"/><Setter Property="Foreground" Value="{StaticResource Muted}"/></Trigger>
    </Style.Triggers>
  </Style>
  <Style x:Key="BtnDock" TargetType="Button" BasedOn="{StaticResource Btn}">
    <Setter Property="Background" Value="{StaticResource Card3}"/>
    <Setter Property="BorderBrush" Value="{StaticResource Clear}"/>
    <Setter Property="Height" Value="{StaticResource HDockCtl}"/>
    <Setter Property="FontSize" Value="{StaticResource FsBody}"/>
    <Style.Triggers>
      <Trigger Property="IsMouseOver" Value="True"><Setter Property="Background" Value="{StaticResource Card4}"/><Setter Property="BorderBrush" Value="{StaticResource Clear}"/></Trigger>
      <Trigger Property="IsPressed" Value="True"><Setter Property="Background" Value="{StaticResource Card3}"/></Trigger>
    </Style.Triggers>
  </Style>
  <Style x:Key="BtnDockPrimary" TargetType="Button" BasedOn="{StaticResource BtnPrimary}">
    <Setter Property="Height" Value="{StaticResource HDockCtl}"/><Setter Property="FontSize" Value="{StaticResource FsBody}"/><Setter Property="Padding" Value="16,0"/>
  </Style>
  <Style x:Key="BtnNotice" TargetType="Button" BasedOn="{StaticResource Btn}">
    <Setter Property="Border.CornerRadius" Value="{StaticResource RInner}"/>
    <Setter Property="FocusVisualStyle" Value="{StaticResource Focus6}"/>
    <Setter Property="Background" Value="{StaticResource Act}"/>
    <Setter Property="BorderBrush" Value="{StaticResource Clear}"/>
    <Setter Property="Height" Value="{StaticResource HSmall}"/>
    <Setter Property="FontSize" Value="{StaticResource FsSmall}"/>
    <Setter Property="FontWeight" Value="SemiBold"/>
    <Style.Triggers>
      <Trigger Property="IsMouseOver" Value="True"><Setter Property="Background" Value="{StaticResource ActHover}"/><Setter Property="BorderBrush" Value="{StaticResource Clear}"/></Trigger>
      <Trigger Property="IsPressed" Value="True"><Setter Property="Background" Value="{StaticResource Act}"/></Trigger>
    </Style.Triggers>
  </Style>
  <Style x:Key="BtnIcon" TargetType="Button" BasedOn="{StaticResource Btn}">
    <Setter Property="Background" Value="{StaticResource Clear}"/>
    <Setter Property="BorderBrush" Value="{StaticResource Clear}"/>
    <Setter Property="Foreground" Value="{StaticResource Muted}"/>
    <Setter Property="Width" Value="{StaticResource HCtl}"/>
    <Setter Property="Padding" Value="0"/>
    <Style.Triggers>
      <Trigger Property="IsMouseOver" Value="True"><Setter Property="Background" Value="{StaticResource Card2}"/><Setter Property="BorderBrush" Value="{StaticResource Clear}"/><Setter Property="Foreground" Value="{StaticResource Text}"/></Trigger>
      <Trigger Property="IsPressed" Value="True"><Setter Property="Background" Value="{StaticResource Card3}"/></Trigger>
    </Style.Triggers>
  </Style>
  <Style x:Key="BtnRow" TargetType="Button" BasedOn="{StaticResource BtnIcon}">
    <Setter Property="Border.CornerRadius" Value="{StaticResource RInner}"/>
    <Setter Property="FocusVisualStyle" Value="{StaticResource Focus6}"/>
    <Setter Property="Width" Value="{StaticResource HSmall}"/><Setter Property="Height" Value="{StaticResource HSmall}"/>
    <Style.Triggers>
      <Trigger Property="IsMouseOver" Value="True"><Setter Property="Background" Value="{StaticResource Card3}"/></Trigger>
      <Trigger Property="IsPressed" Value="True"><Setter Property="Background" Value="{StaticResource Card4}"/></Trigger>
    </Style.Triggers>
  </Style>
  <!-- the grey words at the right of a heading: 28 tall to click, 20 tall in the layout, their text on the page's edge -->
  <Style x:Key="BtnLink" TargetType="Button" BasedOn="{StaticResource BtnNotice}">
    <Setter Property="Background" Value="{StaticResource Clear}"/>
    <Setter Property="Foreground" Value="{StaticResource Faint}"/>
    <Setter Property="FontWeight" Value="Medium"/>
    <Setter Property="Padding" Value="8,0"/>
    <Setter Property="Margin" Value="0,-4,-8,-4"/>
    <Style.Triggers>
      <Trigger Property="IsMouseOver" Value="True"><Setter Property="Background" Value="{StaticResource Clear}"/><Setter Property="Foreground" Value="{StaticResource Text}"/></Trigger>
      <Trigger Property="IsPressed" Value="True"><Setter Property="Background" Value="{StaticResource Card2}"/></Trigger>
      <Trigger Property="IsEnabled" Value="False"><Setter Property="Foreground" Value="{StaticResource Off}"/></Trigger>
    </Style.Triggers>
  </Style>

  <!-- ============ CHOICES ============ -->
  <Style x:Key="SegWell" TargetType="Border">
    <Setter Property="Background" Value="{StaticResource Card}"/><Setter Property="BorderBrush" Value="{StaticResource Line2}"/><Setter Property="BorderThickness" Value="{StaticResource Hair}"/>
    <Setter Property="CornerRadius" Value="{StaticResource RControl}"/><Setter Property="Padding" Value="0,1"/><Setter Property="Height" Value="{StaticResource HField}"/>
  </Style>
  <Style x:Key="Seg" TargetType="RadioButton">
    <Setter Property="FocusVisualStyle" Value="{StaticResource Focus6}"/>
    <Setter Property="Foreground" Value="{StaticResource Faint}"/>
    <Setter Property="FontSize" Value="{StaticResource FsSmall}"/>
    <Setter Property="FontWeight" Value="Medium"/>
    <Setter Property="Cursor" Value="Hand"/>
    <Setter Property="Height" Value="{StaticResource HSeg}"/>
    <Setter Property="Margin" Value="1,0"/>
    <Setter Property="Template"><Setter.Value>
      <ControlTemplate TargetType="RadioButton">
        <Grid Background="{StaticResource Clear}">
          <!-- the raised block is its own layer: a shadow on the text's parent would blur the text -->
          <Border x:Name="s" CornerRadius="{StaticResource RInner}" Background="{StaticResource Card3}" Effect="{StaticResource ShPick}" Visibility="Collapsed"/>
          <ContentPresenter Margin="6,0" HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Grid>
        <ControlTemplate.Triggers><Trigger Property="IsChecked" Value="True"><Setter TargetName="s" Property="Visibility" Value="Visible"/></Trigger></ControlTemplate.Triggers>
      </ControlTemplate>
    </Setter.Value></Setter>
    <Style.Triggers>
      <Trigger Property="IsMouseOver" Value="True"><Setter Property="Foreground" Value="{StaticResource Text}"/></Trigger>
      <Trigger Property="IsChecked" Value="True"><Setter Property="Foreground" Value="{StaticResource Picked}"/></Trigger>
      <Trigger Property="IsEnabled" Value="False"><Setter Property="Foreground" Value="{StaticResource Off}"/></Trigger>
      <MultiTrigger><MultiTrigger.Conditions><Condition Property="IsEnabled" Value="False"/><Condition Property="IsChecked" Value="True"/></MultiTrigger.Conditions><Setter Property="Foreground" Value="{StaticResource Muted}"/></MultiTrigger>
    </Style.Triggers>
  </Style>
  <Style x:Key="Tile" TargetType="RadioButton">
    <Setter Property="FocusVisualStyle" Value="{StaticResource Focus8}"/>
    <Setter Property="Background" Value="{StaticResource Card}"/>
    <Setter Property="BorderBrush" Value="{StaticResource Line}"/>
    <Setter Property="Foreground" Value="{StaticResource Text}"/>
    <Setter Property="Cursor" Value="Hand"/>
    <Setter Property="MinHeight" Value="{StaticResource HTile}"/>
    <Setter Property="Template"><Setter.Value>
      <ControlTemplate TargetType="RadioButton">
        <Border x:Name="b" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{StaticResource Hair}" CornerRadius="{StaticResource RControl}" RenderTransformOrigin="0.5,0.5" SnapsToDevicePixels="True">
          <Grid>
            <ContentPresenter Margin="12,8" VerticalAlignment="Center"/>
            <Border x:Name="k" Width="16" Height="16" Margin="5" HorizontalAlignment="Right" VerticalAlignment="Top" CornerRadius="{StaticResource RMark}" Background="{StaticResource Accent}" Visibility="Collapsed">
              <ContentControl Style="{StaticResource Ico}" Tag="{StaticResource IcoTick}" Foreground="{StaticResource Picked}" Width="12" Height="12"/>
            </Border>
          </Grid>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsChecked" Value="True"><Setter TargetName="k" Property="Visibility" Value="Visible"/></Trigger>
          <Trigger Property="IsPressed" Value="True"><Setter TargetName="b" Property="RenderTransform"><Setter.Value><ScaleTransform ScaleX="0.98" ScaleY="0.98"/></Setter.Value></Setter></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate>
    </Setter.Value></Setter>
    <Style.Triggers>
      <Trigger Property="IsMouseOver" Value="True"><Setter Property="Background" Value="{StaticResource Card2}"/><Setter Property="BorderBrush" Value="{StaticResource Line2}"/></Trigger>
      <Trigger Property="IsChecked" Value="True"><Setter Property="Background" Value="{StaticResource Card2}"/><Setter Property="BorderBrush" Value="{StaticResource Accent}"/></Trigger>
      <Trigger Property="IsEnabled" Value="False"><Setter Property="Foreground" Value="{StaticResource Off}"/></Trigger>
    </Style.Triggers>
  </Style>

  <!-- ============ SURFACES ============ -->
  <Style x:Key="Group" TargetType="Border">
    <Setter Property="Background" Value="{StaticResource Card}"/><Setter Property="BorderBrush" Value="{StaticResource Line}"/><Setter Property="BorderThickness" Value="{StaticResource Hair}"/><Setter Property="CornerRadius" Value="{StaticResource RSurface}"/>
  </Style>
  <Style x:Key="NoticeBar" TargetType="Border">
    <Setter Property="Background" Value="{StaticResource Notice}"/><Setter Property="BorderBrush" Value="{StaticResource Line3}"/><Setter Property="BorderThickness" Value="{StaticResource Hair}"/><Setter Property="CornerRadius" Value="{StaticResource RSurface}"/>
    <Setter Property="Padding" Value="13,5,5,5"/><Setter Property="MinHeight" Value="40"/><Setter Property="Margin" Value="0,0,0,16"/>
  </Style>
  <Style x:Key="NoticeDot" TargetType="Border">
    <Setter Property="Width" Value="8"/><Setter Property="Height" Value="8"/><Setter Property="CornerRadius" Value="{StaticResource RMark}"/><Setter Property="Margin" Value="0,0,8,0"/><Setter Property="VerticalAlignment" Value="Center"/>
  </Style>

  <!-- ============ BARS ============ -->
  <Style x:Key="Bar" TargetType="ProgressBar">
    <Setter Property="Height" Value="3"/>
    <Setter Property="Foreground" Value="{StaticResource Accent}"/>
    <Setter Property="Template"><Setter.Value>
      <ControlTemplate TargetType="ProgressBar">
        <Grid><Border x:Name="PART_Track" CornerRadius="{StaticResource RBar}" Background="{StaticResource Card3}"/><Border x:Name="PART_Indicator" CornerRadius="{StaticResource RBar}" Background="{TemplateBinding Foreground}" HorizontalAlignment="Left"/></Grid>
      </ControlTemplate>
    </Setter.Value></Setter>
  </Style>
  <Style x:Key="Range" TargetType="Slider">
    <Setter Property="FocusVisualStyle" Value="{StaticResource Focus8}"/>
    <Setter Property="Height" Value="{StaticResource HField}"/>
    <Setter Property="Foreground" Value="{StaticResource Muted}"/>
    <Setter Property="Background" Value="{StaticResource Picked}"/>
    <Setter Property="Cursor" Value="Hand"/>
    <Setter Property="Template"><Setter.Value>
      <ControlTemplate TargetType="Slider">
        <Grid Background="{StaticResource Clear}">
          <Border Height="4" CornerRadius="{StaticResource RBar}" Background="{StaticResource Card3}" VerticalAlignment="Center"/>
          <Track x:Name="PART_Track">
            <Track.DecreaseRepeatButton><RepeatButton Command="Slider.DecreaseLarge" Focusable="False" Foreground="{TemplateBinding Foreground}"><RepeatButton.Template><ControlTemplate TargetType="RepeatButton">
              <Border Background="{StaticResource Clear}"><Border Height="4" CornerRadius="{StaticResource RBar}" Background="{TemplateBinding Foreground}" VerticalAlignment="Center"/></Border>
            </ControlTemplate></RepeatButton.Template></RepeatButton></Track.DecreaseRepeatButton>
            <Track.IncreaseRepeatButton><RepeatButton Command="Slider.IncreaseLarge" Focusable="False"><RepeatButton.Template><ControlTemplate TargetType="RepeatButton"><Border Background="{StaticResource Clear}"/></ControlTemplate></RepeatButton.Template></RepeatButton></Track.IncreaseRepeatButton>
            <Track.Thumb><Thumb Width="14" Height="14" Background="{TemplateBinding Background}"><Thumb.Template><ControlTemplate TargetType="Thumb">
              <Border CornerRadius="{StaticResource RMark}" Background="{TemplateBinding Background}" Effect="{StaticResource ShPick}"/>
            </ControlTemplate></Thumb.Template></Thumb></Track.Thumb>
          </Track>
        </Grid>
      </ControlTemplate>
    </Setter.Value></Setter>
    <Style.Triggers>
      <Trigger Property="IsMouseOver" Value="True"><Setter Property="Foreground" Value="{StaticResource Text}"/></Trigger>
      <Trigger Property="IsEnabled" Value="False"><Setter Property="Foreground" Value="{StaticResource Off}"/><Setter Property="Background" Value="{StaticResource Muted}"/></Trigger>
    </Style.Triggers>
  </Style>
  <Style TargetType="ScrollBar">
    <Setter Property="Width" Value="8"/><Setter Property="MinWidth" Value="0"/>
    <Setter Property="Background" Value="{StaticResource Line3}"/>
    <Setter Property="Template"><Setter.Value>
      <ControlTemplate TargetType="ScrollBar">
        <Track x:Name="PART_Track" IsDirectionReversed="True">
          <Track.Resources><sys:Double x:Key="{x:Static SystemParameters.VerticalScrollBarButtonHeightKey}">56</sys:Double></Track.Resources><!-- the handle never gets shorter than 28, however long the list -->
          <Track.DecreaseRepeatButton><RepeatButton Command="ScrollBar.PageUpCommand" Focusable="False" Opacity="0"/></Track.DecreaseRepeatButton>
          <Track.IncreaseRepeatButton><RepeatButton Command="ScrollBar.PageDownCommand" Focusable="False" Opacity="0"/></Track.IncreaseRepeatButton>
          <Track.Thumb><Thumb Background="{TemplateBinding Background}"><Thumb.Template><ControlTemplate TargetType="Thumb"><Border Margin="2,0" CornerRadius="{StaticResource RBar}" Background="{TemplateBinding Background}"/></ControlTemplate></Thumb.Template></Thumb></Track.Thumb>
        </Track>
      </ControlTemplate>
    </Setter.Value></Setter>
    <Style.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter Property="Background" Value="{StaticResource Off}"/></Trigger></Style.Triggers>
  </Style>
  <!-- the scrollbar floats in the page's margin, so showing it never moves the page -->
  <Style x:Key="Page" TargetType="ScrollViewer">
    <Setter Property="Focusable" Value="False"/>
    <Setter Property="Template"><Setter.Value>
      <ControlTemplate TargetType="ScrollViewer">
        <Grid>
          <ScrollContentPresenter/>
          <ScrollBar x:Name="PART_VerticalScrollBar" HorizontalAlignment="Right" Margin="0,4,2,4" Maximum="{TemplateBinding ScrollableHeight}" ViewportSize="{TemplateBinding ViewportHeight}"
                     Value="{Binding VerticalOffset, Mode=OneWay, RelativeSource={RelativeSource TemplatedParent}}" Visibility="{TemplateBinding ComputedVerticalScrollBarVisibility}"/>
        </Grid>
      </ControlTemplate>
    </Setter.Value></Setter>
  </Style>
  <Style TargetType="ToolTip">
    <Setter Property="FontFamily" Value="{DynamicResource Sans}"/>
    <Setter Property="FontSize" Value="{StaticResource FsSmall}"/>
    <Setter Property="Foreground" Value="{StaticResource Text}"/>
    <Setter Property="HasDropShadow" Value="False"/>
    <Setter Property="ContentTemplate"><Setter.Value><DataTemplate><TextBlock Text="{Binding}" TextWrapping="Wrap" MaxWidth="340"/></DataTemplate></Setter.Value></Setter>
    <Setter Property="Template"><Setter.Value>
      <ControlTemplate TargetType="ToolTip"><Border Background="{StaticResource Card3}" BorderBrush="{StaticResource Line3}" BorderThickness="{StaticResource Hair}" CornerRadius="{StaticResource RControl}" Padding="10,6"><ContentPresenter/></Border></ControlTemplate>
    </Setter.Value></Setter>
  </Style>
</ResourceDictionary>
'@

# ------------------------------------------------------------------ UI layout
[xml]$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Shrnk" Width="760" Height="720" MinWidth="520" MinHeight="480"
        Background="{StaticResource Bg}" Foreground="{StaticResource Text}" FontFamily="{DynamicResource Sans}" FontSize="{StaticResource FsBody}"
        AllowDrop="True" WindowStartupLocation="CenterScreen" UseLayoutRounding="True" SnapsToDevicePixels="True"
        TextOptions.TextFormattingMode="Ideal" TextOptions.TextRenderingMode="ClearType">
  <!-- header, page and bottom bar share one column: 16 from the window's sides, never wider than 960, so their edges line up -->
  <Grid>
    <Grid.RowDefinitions><RowDefinition Height="{StaticResource HHeaderRow}"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>

    <Grid MaxWidth="968" Margin="16,0,8,0">
      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
      <StackPanel VerticalAlignment="Center">
        <TextBlock Text="Shrnk" Style="{StaticResource TTitle}"/>
        <TextBlock x:Name="HeaderSub" Text="Every audio track kept · originals never touched" Style="{StaticResource TMeta}" Margin="0,1,0,0"/>
      </StackPanel>
      <TextBlock x:Name="VersionText" Grid.Column="1" Style="{StaticResource TMeta}" FontFamily="{DynamicResource Mono}" Margin="12,0,8,0"/>
      <Button x:Name="BtnUpdates" Grid.Column="2" Style="{StaticResource BtnIcon}" ToolTip="Check for updates" AutomationProperties.Name="Check for updates">
        <ContentControl Style="{StaticResource Ico}" Tag="{StaticResource IcoUpdate}"/>
      </Button>
    </Grid>

    <ScrollViewer x:Name="Scroller" Grid.Row="1" Style="{StaticResource Page}" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
      <StackPanel MaxWidth="{StaticResource WPage}" Margin="16,4,16,24">

        <!-- messages -->
        <Border x:Name="UpdateBanner" Style="{StaticResource NoticeBar}" Visibility="Collapsed">
          <DockPanel>
            <Button x:Name="BtnInstallUpdate" DockPanel.Dock="Right" Content="Install &amp; restart" Style="{StaticResource BtnNotice}" Margin="12,0,0,0"/>
            <Border Style="{StaticResource NoticeDot}" Background="{StaticResource Accent}"/>
            <TextBlock x:Name="UpdateText" Style="{StaticResource TWrap}"/>
          </DockPanel>
        </Border>
        <Border x:Name="Banner" Style="{StaticResource NoticeBar}" Visibility="Collapsed">
          <DockPanel>
            <Button x:Name="BtnInstall" DockPanel.Dock="Right" Content="Install FFmpeg" Style="{StaticResource BtnNotice}" Margin="12,0,0,0"/>
            <Border Style="{StaticResource NoticeDot}" Background="{StaticResource Warn}"/>
            <TextBlock x:Name="BannerText" Style="{StaticResource TWrap}" Text="FFmpeg isn't installed yet. It's free and does the compressing."/>
          </DockPanel>
        </Border>

        <!-- preset -->
        <DockPanel Height="20" Margin="0,0,0,12">
          <Button x:Name="BtnCustomize" DockPanel.Dock="Right" Content="Customize" Style="{StaticResource BtnLink}"/>
          <TextBlock Text="Preset" Style="{StaticResource THead}"/>
        </DockPanel>
        <Grid>
          <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="8"/><ColumnDefinition Width="*"/><ColumnDefinition Width="8"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
          <RadioButton x:Name="RbPBest" GroupName="preset" Style="{StaticResource Tile}" ToolTip="Quality 18 · slowest, most careful encoding · every frame the same quality">
            <StackPanel><TextBlock Text="Best quality" Style="{StaticResource TTileName}"/><TextBlock Text="Biggest files" Style="{StaticResource TTileNote}"/></StackPanel>
          </RadioButton>
          <RadioButton x:Name="RbPBal" Grid.Column="2" GroupName="preset" Style="{StaticResource Tile}" ToolTip="Quality 21 · balanced speed · smart bit allocation. Hard to tell from the original.">
            <StackPanel><TextBlock Text="Balanced" Style="{StaticResource TTileName}"/><TextBlock Text="Recommended" Style="{StaticResource TTileNote}"/></StackPanel>
          </RadioButton>
          <RadioButton x:Name="RbPSmall" Grid.Column="4" GroupName="preset" Style="{StaticResource Tile}" ToolTip="Quality 25 · balanced speed · smart bit allocation. Noticeably smaller files.">
            <StackPanel><TextBlock Text="Smallest" Style="{StaticResource TTileName}"/><TextBlock Text="Still looks good" Style="{StaticResource TTileNote}"/></StackPanel>
          </RadioButton>
        </Grid>
        <TextBlock x:Name="PresetNote" Style="{StaticResource TNote}" Margin="0,8,0,0"/>

        <!-- everything else, folded away until Customize. Every field is its name with its control under it; two across when there's room (Set-Fields) -->
        <Border x:Name="AdvPanel" Style="{StaticResource Group}" Padding="15" Margin="0,12,0,0" Visibility="Collapsed">
          <Grid x:Name="Fields">
            <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="24"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
            <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>

            <StackPanel>
              <DockPanel Margin="0,0,0,8">
                <TextBlock x:Name="QualityLabel" DockPanel.Dock="Right" Style="{StaticResource TLabel}" Foreground="{StaticResource Muted}"/>
                <TextBlock Text="Quality" Style="{StaticResource TLabel}"/>
              </DockPanel>
              <Grid>
                <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="12"/><ColumnDefinition Width="46"/></Grid.ColumnDefinitions>
                <Slider x:Name="QualitySlider" Style="{StaticResource Range}" Minimum="16" Maximum="30" Value="22" IsSnapToTickEnabled="True" TickFrequency="1"
                        ToolTip="Left: higher quality, bigger files. Right: smaller files." AutomationProperties.Name="Quality"/>
                <Border Grid.Column="2" Style="{StaticResource SegWell}">
                  <TextBlock x:Name="QualityValue" Style="{StaticResource T}" FontFamily="{DynamicResource Mono}" HorizontalAlignment="Center" ToolTip="{x:Null}"/>
                </Border>
              </Grid>
            </StackPanel>
            <StackPanel>
              <TextBlock Text="Speed" Style="{StaticResource TLabel}" Margin="0,0,0,8"/>
              <Border Style="{StaticResource SegWell}"><UniformGrid Rows="1">
                <RadioButton x:Name="RbMax" GroupName="speed" Style="{StaticResource Seg}" Content="Max quality"/>
                <RadioButton x:Name="RbBal" GroupName="speed" Style="{StaticResource Seg}" Content="Balanced"/>
                <RadioButton x:Name="RbFast" GroupName="speed" Style="{StaticResource Seg}" Content="Fast"/>
              </UniformGrid></Border>
            </StackPanel>
            <StackPanel>
              <TextBlock Text="Bit allocation" Style="{StaticResource TLabel}" Margin="0,0,0,8" ToolTip="How bits are spread across the video"/>
              <Border Style="{StaticResource SegWell}"><UniformGrid Rows="1">
                <RadioButton x:Name="RbSmart" GroupName="mode" Style="{StaticResource Seg}" Content="Smart" ToolTip="Spends bits where you'd notice them. Smaller files, same look."/>
                <RadioButton x:Name="RbConst" GroupName="mode" Style="{StaticResource Seg}" Content="Constant" ToolTip="Every frame gets exactly the same quality. Bigger files."/>
              </UniformGrid></Border>
            </StackPanel>
            <StackPanel>
              <TextBlock Text="Format" Style="{StaticResource TLabel}" Margin="0,0,0,8"/>
              <Border Style="{StaticResource SegWell}"><UniformGrid Rows="1">
                <RadioButton x:Name="RbHevc" GroupName="codec" Style="{StaticResource Seg}" Content="HEVC · Premiere"/>
                <RadioButton x:Name="RbAv1" GroupName="codec" Style="{StaticResource Seg}" Content="AV1 · smallest"/>
              </UniformGrid></Border>
            </StackPanel>
            <StackPanel>
              <TextBlock Text="Encoder" Style="{StaticResource TLabel}" Margin="0,0,0,8"/>
              <Border Style="{StaticResource SegWell}"><UniformGrid x:Name="EngineList" Rows="1"/></Border>
              <TextBlock x:Name="EngineInfo" Style="{StaticResource TNote}" Margin="0,6,0,0"/>
            </StackPanel>
            <StackPanel>
              <TextBlock Text="Videos at once" Style="{StaticResource TLabel}" Margin="0,0,0,8" ToolTip="How many videos compress at the same time"/>
              <Border Style="{StaticResource SegWell}"><UniformGrid Rows="1">
                <RadioButton x:Name="RbJ1" GroupName="jobs" Style="{StaticResource Seg}" Content="1"/>
                <RadioButton x:Name="RbJ2" GroupName="jobs" Style="{StaticResource Seg}" Content="2"/>
                <RadioButton x:Name="RbJ3" GroupName="jobs" Style="{StaticResource Seg}" Content="3"/>
              </UniformGrid></Border>
            </StackPanel>
            <StackPanel>
              <TextBlock Text="Save to" Style="{StaticResource TLabel}" Margin="0,0,0,8"/>
              <Border Style="{StaticResource SegWell}"><UniformGrid Rows="1">
                <RadioButton x:Name="RbOutNext" GroupName="out" Style="{StaticResource Seg}" Content="Compressed folder"/>
                <RadioButton x:Name="RbOutCustom" GroupName="out" Style="{StaticResource Seg}" Content="Choose folder…"/>
              </UniformGrid></Border>
              <TextBlock x:Name="OutPathText" Style="{StaticResource TNote}" Margin="0,6,0,0"/>
            </StackPanel>
            <StackPanel>
              <TextBlock Text="Auto-compress folder" Style="{StaticResource TLabel}" Margin="0,0,0,8" ToolTip="Compresses a folder, then new recordings as they land"/>
              <StackPanel Orientation="Horizontal" Height="{StaticResource HField}">
                <Button x:Name="BtnWatch" Content="Choose folder…" Style="{StaticResource Btn}"/>
                <Button x:Name="BtnWatchOff" Content="Turn off" Style="{StaticResource Btn}" Margin="8,0,0,0" Visibility="Collapsed"/>
              </StackPanel>
              <TextBlock x:Name="WatchText" Style="{StaticResource TNote}" Margin="0,6,0,0"/>
            </StackPanel>
          </Grid>
        </Border>

        <!-- recordings -->
        <DockPanel Height="20" Margin="0,24,0,12">
          <Button x:Name="BtnClear" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource BtnLink}" Margin="8,-4,-8,-4" ToolTip="Empty the list. Your files aren't touched."/>
          <Button x:Name="BtnAddMore" DockPanel.Dock="Right" Content="Add" Style="{StaticResource BtnLink}" ToolTip="Add recordings (Ctrl+O)"/>
          <TextBlock x:Name="RecTitle" Text="Recordings" Style="{StaticResource THead}"/>
        </DockPanel>
        <Grid>
          <Border x:Name="EmptyText" Style="{StaticResource Group}" MinHeight="220" Padding="16">
            <StackPanel VerticalAlignment="Center" HorizontalAlignment="Center">
              <Border Width="36" Height="36" CornerRadius="{StaticResource RControl}" Background="{StaticResource Card2}" HorizontalAlignment="Center">
                <ContentControl Style="{StaticResource Ico}" Tag="{StaticResource IcoDrop}" Foreground="{StaticResource Text}"/>
              </Border>
              <TextBlock Text="Drop recordings here" Style="{StaticResource TTitle}" HorizontalAlignment="Center" Margin="0,12,0,0"/>
              <TextBlock Text="Files or whole folders · MP4, MKV, MOV, FLV, MXF" Style="{StaticResource TNote}" HorizontalAlignment="Center" Margin="0,4,0,16"/>
              <StackPanel Orientation="Horizontal" HorizontalAlignment="Center">
                <Button x:Name="BtnAddFiles" Style="{StaticResource BtnPrimary}">
                  <StackPanel Orientation="Horizontal"><ContentControl Style="{StaticResource Ico}" Tag="{StaticResource IcoPlus}" Margin="-2,0,6,0"/><TextBlock Text="Add files" VerticalAlignment="Center"/></StackPanel>
                </Button>
                <Button x:Name="BtnAddFolder" Content="Add folder" Style="{StaticResource Btn}" Margin="8,0,0,0"/>
              </StackPanel>
            </StackPanel>
          </Border>
          <Border x:Name="ListCard" Style="{StaticResource Group}" Padding="3" Visibility="Collapsed">
            <!-- each row draws the hairline above itself; the clip hides the first one -->
            <Border ClipToBounds="True">
              <ItemsControl x:Name="Queue" Margin="0,-1,0,0" Focusable="False">
                <ItemsControl.ItemTemplate>
                  <DataTemplate>
                    <StackPanel>
                      <Border Height="1" Margin="10,0" Background="{StaticResource Line}"/>
                      <Border x:Name="row" CornerRadius="{StaticResource RControl}" Padding="10,7" MinHeight="{StaticResource HRow}" Cursor="Hand" Background="{StaticResource Clear}">
                        <Grid VerticalAlignment="Center">
                          <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                          <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
                          <StackPanel VerticalAlignment="Center" Margin="0,0,12,0">
                            <TextBlock Text="{Binding Name}" Style="{StaticResource TName}"/>
                            <TextBlock Text="{Binding Detail}" Style="{StaticResource TNote}" Margin="0,2,0,0"/>
                          </StackPanel>
                          <!-- shows on hover, when the row is picked, and when the keyboard reaches it -->
                          <StackPanel x:Name="acts" Grid.Column="1" Orientation="Horizontal" Opacity="0" Margin="0,0,8,0">
                            <Button Tag="show" Style="{StaticResource BtnRow}" ToolTip="Show in File Explorer" AutomationProperties.Name="Show in File Explorer"><ContentControl Style="{StaticResource Ico}" Tag="{StaticResource IcoFolder}"/></Button>
                            <Button Tag="remove" Style="{StaticResource BtnRow}" ToolTip="Remove from the list (Delete)" AutomationProperties.Name="Remove from the list"><ContentControl Style="{StaticResource Ico}" Tag="{StaticResource IcoClose}"/></Button>
                          </StackPanel>
                          <Border x:Name="pill" Grid.Column="2" CornerRadius="{StaticResource RInner}" Padding="8,3" Background="{StaticResource Act}" VerticalAlignment="Center">
                            <TextBlock x:Name="word" Text="{Binding Status}" Style="{StaticResource TMeta}" Foreground="{StaticResource Muted}" FontWeight="SemiBold" ToolTip="{x:Null}"/>
                          </Border>
                          <ProgressBar x:Name="bar" Grid.Row="1" Grid.ColumnSpan="3" Style="{StaticResource Bar}" Maximum="100" Margin="0,8,0,1" Visibility="Collapsed" Value="{Binding Progress, Mode=OneWay}"/>
                        </Grid>
                      </Border>
                    </StackPanel>
                    <DataTemplate.Triggers>
                      <Trigger SourceName="row" Property="IsMouseOver" Value="True"><Setter TargetName="row" Property="Background" Value="{StaticResource Wash}"/><Setter TargetName="acts" Property="Opacity" Value="1"/></Trigger>
                      <Trigger SourceName="row" Property="IsKeyboardFocusWithin" Value="True"><Setter TargetName="acts" Property="Opacity" Value="1"/></Trigger>
                      <DataTrigger Binding="{Binding Selected}" Value="True"><Setter TargetName="row" Property="Background" Value="{StaticResource Card2}"/><Setter TargetName="acts" Property="Opacity" Value="1"/></DataTrigger>
                      <DataTrigger Binding="{Binding Tone}" Value="run"><Setter TargetName="pill" Property="Background" Value="{StaticResource AccentSoft}"/><Setter TargetName="word" Property="Foreground" Value="{StaticResource AccentText}"/><Setter TargetName="bar" Property="Visibility" Value="Visible"/></DataTrigger>
                      <DataTrigger Binding="{Binding Tone}" Value="done"><Setter TargetName="pill" Property="Background" Value="{StaticResource OkSoft}"/><Setter TargetName="word" Property="Foreground" Value="{StaticResource Ok}"/></DataTrigger>
                      <DataTrigger Binding="{Binding Tone}" Value="fail"><Setter TargetName="pill" Property="Background" Value="{StaticResource BadSoft}"/><Setter TargetName="word" Property="Foreground" Value="{StaticResource Bad}"/></DataTrigger>
                    </DataTemplate.Triggers>
                  </DataTemplate>
                </ItemsControl.ItemTemplate>
              </ItemsControl>
            </Border>
          </Border>
          <!-- lights up while something is dragged over the window -->
          <Border x:Name="DropRect" BorderBrush="{StaticResource Accent}" BorderThickness="2" CornerRadius="{StaticResource RSurface}" IsHitTestVisible="False" Visibility="Hidden"/>
        </Grid>
      </StackPanel>
    </ScrollViewer>
    <Border Grid.Row="1" Height="16" VerticalAlignment="Bottom" IsHitTestVisible="False" Background="{StaticResource FadeOut}"/>

    <!-- the bottom bar has its own row: nothing on the page can pass under it -->
    <Grid x:Name="Dock" Grid.Row="2" MaxWidth="{StaticResource WPage}" Height="{StaticResource HDock}" Margin="16,0,16,16">
      <Border Style="{StaticResource Group}" Effect="{StaticResource ShDock}"/>
      <Grid Margin="8,0">
        <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
        <Button x:Name="BtnTest" Style="{StaticResource BtnDock}" MinWidth="104" ToolTip="Compress 20 seconds of the picked recording with your settings and play it side by side with the original">
          <StackPanel Orientation="Horizontal"><ContentControl Style="{StaticResource Ico}" Tag="{StaticResource IcoPlay}" Margin="0,0,8,0"/><TextBlock x:Name="BtnTestText" Text="Preview" VerticalAlignment="Center"/></StackPanel>
        </Button>
        <StackPanel Grid.Column="1" VerticalAlignment="Center" Margin="12,0">
          <TextBlock x:Name="SummaryText" Style="{StaticResource TNote}" Foreground="{StaticResource Muted}"/>
          <ProgressBar x:Name="OverallBar" Style="{StaticResource Bar}" Maximum="1" Margin="0,5,0,0"/>
        </StackPanel>
        <Button x:Name="BtnStart" Grid.Column="2" Content="Compress" Style="{StaticResource BtnDockPrimary}" MinWidth="112" ToolTip="Start compressing (Ctrl+Enter)"/>
      </Grid>
    </Grid>
  </Grid>
</Window>
'@

# the app's own message window
[xml]$dlgXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        SizeToContent="WidthAndHeight" MinWidth="360" MaxWidth="480" MaxHeight="480" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        Background="{StaticResource Bg}" Foreground="{StaticResource Text}" FontFamily="{DynamicResource Sans}" FontSize="{StaticResource FsBody}"
        UseLayoutRounding="True" SnapsToDevicePixels="True" TextOptions.TextFormattingMode="Ideal" TextOptions.TextRenderingMode="ClearType">
  <Border Padding="16"><Grid>
    <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
    <TextBlock x:Name="DTitle" Style="{StaticResource TTitle}" Margin="0,0,0,8"/>
    <ScrollViewer Grid.Row="1" Style="{StaticResource Page}" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled" Margin="0,0,-12,16"><TextBlock x:Name="DText" Style="{StaticResource TWrap}" Foreground="{StaticResource Muted}" LineHeight="18" Margin="0,0,12,0"/></ScrollViewer>
    <StackPanel Grid.Row="2" Orientation="Horizontal" HorizontalAlignment="Right">
      <Button x:Name="DNo" Content="No" Style="{StaticResource Btn}" MinWidth="72" Margin="0,0,8,0" IsCancel="True" Visibility="Collapsed"/>
      <Button x:Name="DYes" Content="OK" Style="{StaticResource BtnPrimary}" MinWidth="72" IsDefault="True"/>
    </StackPanel>
  </Grid></Border>
</Window>
'@

$app = New-Object System.Windows.Application
$app.ShutdownMode = 'OnExplicitShutdown'
# Newer .NET leaves tooltips open for 24 days. That overflows WPF's timer math when a tick is running late, and every timer
# (so the whole queue) sleeps until the tooltip closes. A minute is plenty.
[System.Windows.Controls.ToolTipService]::ShowDurationProperty.OverrideMetadata([System.Windows.DependencyObject], (New-Object System.Windows.FrameworkPropertyMetadata ([object]60000)))
$app.Resources = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $styleXaml))
# Ricochet's type: Inter for everything, JetBrains Mono for numbers (both bundled; Segoe UI and Consolas if they're missing)
$fontDir = Join-Path $PSScriptRoot 'fonts'
if ([IO.File]::Exists((Join-Path $fontDir 'RCInter-Regular.ttf'))) {
    try {
        $fontBase = New-Object Uri ($fontDir.TrimEnd('\') + '\')
        $app.Resources['Sans'] = (New-Object System.Windows.Media.FontFamily($fontBase, './#RC Inter, Segoe UI Variable Text, Segoe UI')).PSObject.BaseObject   # unwrapped, or WPF refuses it
        $app.Resources['Mono'] = (New-Object System.Windows.Media.FontFamily($fontBase, './#RC Mono, Consolas')).PSObject.BaseObject   # unwrapped, or WPF refuses it
    } catch { }
}

[RC.Native]::SetAppId('Shrnk.App')
$window = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
$iconPath = Join-Path $PSScriptRoot 'icon.ico'
if ([IO.File]::Exists($iconPath)) {
    try {
        $dec = New-Object System.Windows.Media.Imaging.IconBitmapDecoder((New-Object Uri $iconPath), 'None', 'OnLoad')
        $big = $dec.Frames | Sort-Object { $_.PixelWidth } -Descending | Select-Object -First 1
        $window.Icon = $big
    } catch { }
}
$ui = @{}
foreach ($n in 'Banner','BannerText','BtnInstall','DropRect','BtnAddFiles','BtnAddFolder','QualityLabel','QualitySlider',
               'RbHevc','RbAv1','RbOutNext','RbOutCustom','OutPathText','Queue','EmptyText','SummaryText','OverallBar',
               'BtnClear','BtnStart','RbMax','RbBal','RbFast','RbJ1','RbJ2','RbJ3','BtnWatch','BtnWatchOff','WatchText','RbSmart','RbConst','BtnTest','BtnUpdates','VersionText','UpdateBanner','UpdateText','BtnInstallUpdate','EngineList','EngineInfo','QualityValue','BtnTestText','HeaderSub','Scroller','RbPBest','RbPBal','RbPSmall','BtnCustomize','AdvPanel','BtnAddMore','PresetNote','RecTitle','Fields','ListCard','Dock') {
    $ui[$n] = $window.FindName($n)
}
$window.TaskbarItemInfo = New-Object System.Windows.Shell.TaskbarItemInfo

# ------------------------------------------------------------------ state
# what a recording is doing, by name; its colors are in the look above
$C_WAIT = 'wait'; $C_RUN = 'run'; $C_DONE = 'done'; $C_FAIL = 'fail'; $C_SKIP = 'skip'
$Extensions = @('.mp4', '.mkv', '.mov', '.flv', '.mxf')

$script:items = New-Object 'System.Collections.ObjectModel.ObservableCollection[RC.QueueItem]'
$script:selected = $null
$ui.Queue.ItemsSource = $script:items
$script:running = $false
$script:jobs = New-Object System.Collections.ArrayList
$script:savedBytes = [long]0
$script:installProc = $null
$script:ffmpeg = $null; $script:ffprobe = $null

# ------------------------------------------------------------------ settings
$settingsDir  = Join-Path $env:APPDATA 'Shrnk'
$settingsFile = Join-Path $settingsDir 'settings.json'
# settings from before the rename (Recording Compressor) carry over
$oldSettings = Join-Path $env:APPDATA 'RecordingCompressor\settings.json'
if (-not [IO.File]::Exists($settingsFile) -and [IO.File]::Exists($oldSettings)) {
    try { [void][IO.Directory]::CreateDirectory($settingsDir); [IO.File]::Copy($oldSettings, $settingsFile) } catch { }
}
$script:cfg = @{ CQ = 22; Codec = 'hevc'; OutDir = ''; Speed = 'balanced'; Jobs = 2; WatchDir = ''; Mode = 'smart'; Engine = ''; HwSig = ''; HwProbes = @{}; ShowAdv = $false; Win = $null }
if ([IO.File]::Exists($settingsFile)) {
    try {
        $j = [IO.File]::ReadAllText($settingsFile) | ConvertFrom-Json
        if ($j.CQ) { $script:cfg.CQ = [int]$j.CQ }
        if ($j.Codec) { $script:cfg.Codec = [string]$j.Codec }
        if ($j.Speed) { $script:cfg.Speed = [string]$j.Speed }
        if ($j.Mode) { $script:cfg.Mode = [string]$j.Mode }
        if ($j.Engine) { $script:cfg.Engine = [string]$j.Engine }
        if ($j.ShowAdv) { $script:cfg.ShowAdv = [bool]$j.ShowAdv }
        if ($j.Win) { $script:cfg.Win = @{ L = [double]$j.Win.L; T = [double]$j.Win.T; W = [double]$j.Win.W; H = [double]$j.Win.H } }
        if ($j.HwSig) { $script:cfg.HwSig = [string]$j.HwSig }
        if ($j.HwProbes) { $h = @{}; foreach ($pp in $j.HwProbes.PSObject.Properties) { $h[$pp.Name] = [bool]$pp.Value }; $script:cfg.HwProbes = $h }
        if ($j.Jobs) { $script:cfg.Jobs = [math]::Min(3, [math]::Max(1, [int]$j.Jobs)) }
        if ($j.WatchDir -and [IO.Directory]::Exists([string]$j.WatchDir)) { $script:cfg.WatchDir = [string]$j.WatchDir }
        if ($j.OutDir -and [IO.Directory]::Exists([string]$j.OutDir)) { $script:cfg.OutDir = [string]$j.OutDir }
    } catch { }
}
function Save-Settings {
    try {
        [void][IO.Directory]::CreateDirectory($settingsDir)
        [IO.File]::WriteAllText($settingsFile, ($script:cfg | ConvertTo-Json))
    } catch { }
}

# ------------------------------------------------------------------ helpers
function Fmt-Size([double]$b) {
    if ($b -ge 1GB) { return ('{0:N2} GB' -f ($b / 1GB)) }
    return ('{0:N0} MB' -f ($b / 1MB))
}
function Fmt-Left([double]$s) {
    if ($s -ge 5400) { return ('{0:N1} hours' -f ($s / 3600)) }
    if ($s -ge 90) { return ('{0:N0} min' -f ($s / 60)) }
    return 'a minute'
}
function Fmt-Time([double]$s) {
    $t = [TimeSpan]::FromSeconds([math]::Max(0, $s))
    if ($t.TotalHours -ge 1) { return $t.ToString('h\:mm\:ss') }
    return $t.ToString('m\:ss')
}
function Q([string]$s) { return '"' + $s + '"' }

function Find-Tool([string]$name) {
    $exe = "$name.exe"
    $local = Join-Path $PSScriptRoot $exe
    if ([IO.File]::Exists($local)) { return $local }
    $dirs = ($env:Path + ';' + [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' +
             [Environment]::GetEnvironmentVariable('Path', 'User')) -split ';'
    $dirs += (Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Links')
    foreach ($d in $dirs) {
        if (-not $d) { continue }
        try { $p = Join-Path ([Environment]::ExpandEnvironmentVariables($d.Trim())) $exe } catch { continue }
        if ([IO.File]::Exists($p)) { return $p }
    }
    $pkgs = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages'
    if ([IO.Directory]::Exists($pkgs)) {
        $f = Get-ChildItem -LiteralPath $pkgs -Recurse -Filter $exe -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($f) { return $f.FullName }
    }
    return $null
}

function Refresh-Tools {
    $script:ffmpeg = Find-Tool 'ffmpeg'
    $script:ffprobe = Find-Tool 'ffprobe'
    $script:caps = @{}
    if ($script:ffmpeg -and $script:ffprobe) {
        $ui.Banner.Visibility = 'Collapsed'
        if (-not $script:hwReady -and $script:probeQueue.Count -eq 0) { Start-HardwareProbe }
    } else {
        $ui.Banner.Visibility = 'Visible'
    }
    Update-Ui
}

function Run-Capture([string]$exe, [string]$arguments) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $exe; $psi.Arguments = $arguments
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [Text.Encoding]::UTF8
    $p = [Diagnostics.Process]::Start($psi)
    $errTask = $p.StandardError.ReadToEndAsync()
    $out = $p.StandardOutput.ReadToEnd()
    $p.WaitForExit()
    try { $script:lastErr = [string]$errTask.Result } catch { $script:lastErr = '' }
    return $out
}

function Probe-File([string]$path) {
    $json = Run-Capture $script:ffprobe ('-v error -probesize 200M -analyzeduration 200M -show_entries format=duration:stream=codec_type,codec_name,pix_fmt -of json ' + (Q $path))
    $o = $json | ConvertFrom-Json
    $audio = @($o.streams | Where-Object { $_.codec_type -eq 'audio' }).Count
    $dur = 0.0
    if ($o.format -and $o.format.duration) {
        $dur = [double]::Parse([string]$o.format.duration, [Globalization.CultureInfo]::InvariantCulture)
    }
    $v = @($o.streams | Where-Object { $_.codec_type -eq 'video' }) | Select-Object -First 1
    $alpha = ''
    if ([string]$v.pix_fmt -match '^(yuva|ayuv|vuya|gbrap|rgba|bgra|argb|abgr|ya\d)') { $alpha = [string]$v.pix_fmt }
    elseif ($v.codec_name -eq 'dnxhd') {
        # FFmpeg can't read DNxHR's transparency and only says so in a warning
        [void](Run-Capture $script:ffmpeg ('-hide_banner -nostdin -v warning -i ' + (Q $path) + ' -map 0:v:0 -frames:v 1 -f null -'))
        if ($script:lastErr -match 'alpha.{0,20} is not implemented|block alpha') { $alpha = 'unreadable' }
    }
    return @{ Audio = $audio; Duration = $dur; Alpha = $alpha }
}

function Probe-Item($item) {
    $item.Probed = $true
    try {
        $r = Probe-File $item.Path
        $item.AudioTracks = $r.Audio; $item.Duration = $r.Duration
        $tracks = if ($r.Audio -eq 1) { '1 audio track' } else { "$($r.Audio) audio tracks" }
        $item.BaseDetail = "$(Fmt-Size $item.Size) · $(Fmt-Time $r.Duration) · $tracks"
        $item.Alpha = $r.Alpha
        if ($r.Alpha) { $item.BaseDetail += ' · transparent' }
        $item.Detail = $item.BaseDetail
        if ($r.Alpha -eq 'unreadable') {
            Set-State $item 'Failed' 'Would lose mask' $C_FAIL
            $item.Detail = "Left alone: FFmpeg can't read DNxHR transparency. Export it as ProRes 4444 to keep the mask."
        }
    } catch {
        Set-State $item 'Failed' "Can't read" $C_FAIL
        $item.Detail = "Not a readable video file · $(Fmt-Size $item.Size)"
    }
}

function Set-State($item, [string]$state, [string]$status, [string]$tone) {
    $item.State = $state; $item.Status = $status; $item.Tone = $tone
}

function Get-OutPath($item) {
    $dir = if ($script:cfg.OutDir) { $script:cfg.OutDir } else { Join-Path ([IO.Path]::GetDirectoryName($item.Path)) 'Compressed' }
    $ext = if ($item.Alpha) { '.mov' } else { '.mp4' }   # transparency needs ProRes, and ProRes lives in MOV
    $out = Join-Path $dir ([IO.Path]::GetFileNameWithoutExtension($item.Path) + $ext)
    if ($out -eq $item.Path) { $out = Join-Path $dir ([IO.Path]::GetFileNameWithoutExtension($item.Path) + '_compressed' + $ext) }
    return $out
}

function Get-VideoFiles([string]$root) {
    $result = New-Object System.Collections.Generic.List[string]
    $stack = New-Object System.Collections.Generic.Stack[string]
    $stack.Push($root)
    $outDir = if ($script:cfg.OutDir) { $script:cfg.OutDir.TrimEnd('\') } else { '' }
    while ($stack.Count -gt 0) {
        $d = $stack.Pop()
        try {
            foreach ($f in [IO.Directory]::GetFiles($d)) {
                if ($Extensions -contains [IO.Path]::GetExtension($f).ToLower() -and $f -notmatch '\.partial\.(mp4|mov)$') { $result.Add($f) }
            }
            foreach ($sd in [IO.Directory]::GetDirectories($d)) {
                if ([IO.Path]::GetFileName($sd) -eq 'Compressed') { continue }
                if ($outDir -and $sd.TrimEnd('\') -ieq $outDir) { continue }
                $stack.Push($sd)
            }
        } catch { }
    }
    return $result.ToArray()
}

function Test-Busy([string]$f) {
    try {
        if (([DateTime]::Now - [IO.File]::GetLastWriteTime($f)).TotalSeconds -lt 30) { return $true }
        $fs = [IO.File]::Open($f, 'Open', 'Read', 'None'); $fs.Close(); return $false
    } catch { return $true }
}

$script:nextScan = [DateTime]::MinValue
function Scan-Watch {
    $script:nextScan = [DateTime]::Now.AddSeconds(60)
    $dir = $script:cfg.WatchDir
    if (-not $dir) { return }
    if (-not [IO.Directory]::Exists($dir)) { $ui.WatchText.Text = "Can't find $dir (drive unplugged?). Will keep checking."; return }
    $queued = @{}
    foreach ($i in $script:items) { $queued[$i.Path.ToLower()] = $true }
    $new = New-Object System.Collections.Generic.List[string]
    $busy = 0
    foreach ($f in (Get-VideoFiles $dir)) {
        if ($queued.ContainsKey($f.ToLower())) { continue }
        if ([IO.File]::Exists((Get-OutPath @{ Path = $f })) -or [IO.File]::Exists((Get-OutPath @{ Path = $f; Alpha = 'x' }))) { continue }
        if (Test-Busy $f) { $busy++; continue }
        $new.Add($f)
    }
    if ($new.Count -gt 0) { Add-Paths $new.ToArray() }
    $note = if ($busy -gt 0) { " · $busy still recording" } else { '' }
    $ui.WatchText.Text = "Auto-compressing $([IO.Path]::GetFileName($dir.TrimEnd('\'))) · checked $([DateTime]::Now.ToString('h:mm tt'))$note"
    if ($new.Count -gt 0 -and -not $script:running) { Start-Run }
}

function Update-WatchUi {
    if ($script:cfg.WatchDir) {
        $ui.BtnWatch.Content = 'Change…'
        $ui.BtnWatchOff.Visibility = 'Visible'
        $ui.WatchText.Text = "Auto-compressing $([IO.Path]::GetFileName($script:cfg.WatchDir.TrimEnd('\'))) and its subfolders"
    } else {
        $ui.BtnWatch.Content = 'Choose folder…'
        $ui.BtnWatchOff.Visibility = 'Collapsed'
        $ui.WatchText.Text = 'Off'
    }
}

function Add-Paths([string[]]$paths) {
    $files = New-Object System.Collections.Generic.List[string]
    foreach ($p in $paths) {
        if ([IO.Directory]::Exists($p)) {
            foreach ($f in (Get-VideoFiles $p)) { $files.Add($f) }
        } elseif ([IO.File]::Exists($p)) {
            $files.Add($p)
        }
    }
    $existing = @{}
    foreach ($i in $script:items) { $existing[$i.Path.ToLower()] = $true }
    foreach ($f in $files) {
        $ext = [IO.Path]::GetExtension($f).ToLower()
        if ($Extensions -notcontains $ext) { continue }
        if ($f -match '\.partial\.(mp4|mov)$') { continue }
        if ([IO.Path]::GetFileName([IO.Path]::GetDirectoryName($f)) -eq 'Compressed') { continue }
        if ($existing.ContainsKey($f.ToLower())) { continue }
        $existing[$f.ToLower()] = $true
        $item = New-Object RC.QueueItem
        $item.Path = $f
        $item.Name = [IO.Path]::GetFileName($f)
        $item.Size = (New-Object IO.FileInfo $f).Length
        $item.Detail = "$(Fmt-Size $item.Size) · reading…"
        Set-State $item 'Waiting' 'Queued' $C_WAIT
        $script:items.Add($item)
    }
    Update-Ui
}

# ------------------------------------------------------------------ encoding
function Run-Exit([string]$exe, [string]$arguments) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $exe; $psi.Arguments = $arguments
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $p = [Diagnostics.Process]::Start($psi)
    $null = $p.StandardOutput.ReadToEndAsync(); $null = $p.StandardError.ReadToEndAsync()
    if (-not $p.WaitForExit(12000)) { try { $p.Kill() } catch { }; return 1 }
    return $p.ExitCode
}

# Checks once whether this GPU/driver/FFmpeg supports an optional feature
$script:caps = @{}
function Test-Cap([string]$codec, [string]$cap) {
    $key = "$codec|$cap"
    if ($script:caps.ContainsKey($key)) { return $script:caps[$key] }
    $opt = if ($cap -eq 'uhq') { '-tune uhq' } else { '-tune hq -split_encode_mode 2' }
    $a = "-hide_banner -loglevel error -f lavfi -i testsrc2=s=1920x1080:r=60:d=0.3 -pix_fmt p010le -c:v $codec -preset p5 $opt -rc vbr -cq 22 -b:v 0 -f null -"
    $ok = (Run-Exit $script:ffmpeg $a) -eq 0
    $script:caps[$key] = $ok
    return $ok
}

# ------------------------------------------------------------------ hardware: which encoders this PC can really use
# Every candidate is tried with a tiny test encode; only what works is offered. Results are cached until the
# graphics cards, the drivers' FFmpeg or this list changes.
$ProbeDefs = [ordered]@{
    'nv_hevc_full' = '-pix_fmt p010le -c:v hevc_nvenc -preset p5 -tune hq -rc vbr -cq 22 -b:v 0 -bf 3 -b_ref_mode middle -spatial-aq 1 -temporal-aq 1'
    'nv_hevc_10'   = '-pix_fmt p010le -c:v hevc_nvenc -preset p5 -rc vbr -cq 22 -b:v 0 -bf 0'
    'nv_hevc_8'    = '-pix_fmt yuv420p -c:v hevc_nvenc -preset p5 -rc vbr -cq 22 -b:v 0 -bf 0'
    'nv_h264'      = '-pix_fmt yuv420p -c:v h264_nvenc -preset p5 -rc vbr -cq 22 -b:v 0'
    'nv_av1'       = '-pix_fmt p010le -c:v av1_nvenc -preset p5 -rc vbr -cq 22 -b:v 0'
    'amf_hevc_10'  = '-pix_fmt p010le -c:v hevc_amf -rc cqp -qp_i 22 -qp_p 22'
    'amf_hevc_8'   = '-pix_fmt yuv420p -c:v hevc_amf -rc cqp -qp_i 22 -qp_p 22'
    'amf_h264'     = '-pix_fmt yuv420p -c:v h264_amf -rc cqp -qp_i 22 -qp_p 22'
    'amf_av1_10'   = '-pix_fmt p010le -c:v av1_amf -rc cqp -qp_i 22 -qp_p 22'
    'amf_av1_8'    = '-pix_fmt yuv420p -c:v av1_amf -rc cqp -qp_i 22 -qp_p 22'
    'qsv_hevc_10'  = '-pix_fmt p010le -c:v hevc_qsv -global_quality 22'
    'qsv_hevc_8'   = '-pix_fmt nv12 -c:v hevc_qsv -global_quality 22'
    'qsv_h264'     = '-pix_fmt nv12 -c:v h264_qsv -global_quality 22'
    'qsv_av1_10'   = '-pix_fmt p010le -c:v av1_qsv -global_quality 22'
    'qsv_av1_8'    = '-pix_fmt nv12 -c:v av1_qsv -global_quality 22'
    'cpu_x265_10'  = '-pix_fmt yuv420p10le -c:v libx265 -preset ultrafast -crf 22 -x265-params log-level=error'
    'cpu_x264'     = '-pix_fmt yuv420p -c:v libx264 -preset ultrafast -crf 22'
    'cpu_svtav1'   = '-pix_fmt yuv420p10le -c:v libsvtav1 -preset 12 -crf 30'
}
$script:gpuNames = @()
try { $script:gpuNames = @(Get-CimInstance Win32_VideoController -ErrorAction Stop | ForEach-Object { [string]$_.Name } | Where-Object { $_ }) } catch { }
$script:probes = @{}
$script:probeQueue = New-Object System.Collections.Queue
$script:hwReady = $false
$script:engines = @()
$script:eng = $null

function Get-HwSig {
    $len = 0; try { $len = (New-Object IO.FileInfo $script:ffmpeg).Length } catch { }
    return "v1|$($script:ffmpeg)|$len|$($script:gpuNames -join ';')"
}

function Start-HardwareProbe {
    if (-not $script:ffmpeg) { return }
    $script:hwReady = $false; $script:probes = @{}; $script:probeQueue.Clear()
    $sig = Get-HwSig
    if ($script:cfg.HwSig -eq $sig -and $script:cfg.HwProbes -and $script:cfg.HwProbes.Count -gt 0) {
        $script:probes = $script:cfg.HwProbes
        Build-Engines
        return
    }
    $names = ($script:gpuNames -join ' ').ToLower()
    $any = -not $names
    foreach ($k in $ProbeDefs.Keys) {
        $vendor = $k.Split('_')[0]
        if ($vendor -eq 'nv'  -and -not ($any -or $names -match 'nvidia|geforce|quadro|rtx')) { continue }
        if ($vendor -eq 'amf' -and -not ($any -or $names -match 'amd|radeon')) { continue }
        if ($vendor -eq 'qsv' -and -not ($any -or $names -match 'intel')) { continue }
        $script:probeQueue.Enqueue($k)
    }
    $ui.EngineInfo.Text = 'Checking what your hardware can do…'
    Update-Ui
}

function Step-HardwareProbe {
    if ($script:hwReady -or $script:probeQueue.Count -eq 0) { return }
    $k = $script:probeQueue.Dequeue()
    $a = "-hide_banner -loglevel error -f lavfi -i testsrc2=s=640x360:r=30:d=0.2 $($ProbeDefs[$k]) -f null -"
    $script:probes[$k] = ((Run-Exit $script:ffmpeg $a) -eq 0)
    if ($script:probeQueue.Count -eq 0) {
        $script:cfg.HwSig = Get-HwSig
        $script:cfg.HwProbes = $script:probes
        Save-Settings
        Build-Engines
    }
}

function Pick-Bits($p, [string]$ten, [string]$eight) {
    if ($p[$ten]) { return 10 } elseif ($eight -and $p[$eight]) { return 8 } else { return 0 }
}

function Build-Engines {
    $p = $script:probes
    $list = New-Object System.Collections.ArrayList
    function GpuName([string]$pattern, [string]$fallback) {
        $n = $script:gpuNames | Where-Object { $_ -match $pattern } | Select-Object -First 1
        if ($n) { return $n } else { return $fallback }
    }
    if ($p['nv_hevc_full'] -or $p['nv_hevc_10'] -or $p['nv_hevc_8'] -or $p['nv_h264']) {
        $main = if ($p['nv_hevc_full']) { @{ Codec = 'hevc'; Bits = 10; BFrames = $true } }
                elseif ($p['nv_hevc_10']) { @{ Codec = 'hevc'; Bits = 10; BFrames = $false } }
                elseif ($p['nv_hevc_8']) { @{ Codec = 'hevc'; Bits = 8; BFrames = $false } }
                else { @{ Codec = 'h264'; Bits = 8; BFrames = $false } }
        [void]$list.Add(@{ Id = 'nvenc'; Short = 'NVIDIA'; Label = (GpuName 'nvidia|geforce|quadro|rtx' 'NVIDIA GPU'); Main = $main
                           Av1 = @{ Ok = [bool]$p['nv_av1']; Bits = 10 } })
    }
    if ($p['amf_hevc_10'] -or $p['amf_hevc_8'] -or $p['amf_h264']) {
        $hb = Pick-Bits $p 'amf_hevc_10' 'amf_hevc_8'
        $main = if ($hb) { @{ Codec = 'hevc'; Bits = $hb } } else { @{ Codec = 'h264'; Bits = 8 } }
        $ab = Pick-Bits $p 'amf_av1_10' 'amf_av1_8'
        [void]$list.Add(@{ Id = 'amf'; Short = 'AMD'; Label = (GpuName 'amd|radeon' 'AMD GPU'); Main = $main; Av1 = @{ Ok = ($ab -gt 0); Bits = $ab } })
    }
    if ($p['qsv_hevc_10'] -or $p['qsv_hevc_8'] -or $p['qsv_h264']) {
        $hb = Pick-Bits $p 'qsv_hevc_10' 'qsv_hevc_8'
        $main = if ($hb) { @{ Codec = 'hevc'; Bits = $hb } } else { @{ Codec = 'h264'; Bits = 8 } }
        $ab = Pick-Bits $p 'qsv_av1_10' 'qsv_av1_8'
        [void]$list.Add(@{ Id = 'qsv'; Short = 'Intel'; Label = (GpuName 'intel' 'Intel graphics'); Main = $main; Av1 = @{ Ok = ($ab -gt 0); Bits = $ab } })
    }
    # The processor always works, just slower
    $cpuMain = if ($p['cpu_x265_10'] -or -not $p.ContainsKey('cpu_x265_10')) { @{ Codec = 'hevc'; Bits = 10 } } else { @{ Codec = 'h264'; Bits = 8 } }
    [void]$list.Add(@{ Id = 'cpu'; Short = 'CPU'; Label = 'Processor (no GPU, slower)'; Main = $cpuMain; Av1 = @{ Ok = [bool]$p['cpu_svtav1']; Bits = 10 } })
    $script:engines = @($list)
    $script:eng = $script:engines | Where-Object { $_.Id -eq $script:cfg.Engine } | Select-Object -First 1
    if (-not $script:eng) { $script:eng = $script:engines[0] }
    $script:hwReady = $true

    # one pill per encoder that works here
    $ui.EngineList.Children.Clear()
    foreach ($e in $script:engines) {
        $rb = New-Object System.Windows.Controls.RadioButton
        $rb.GroupName = 'engine'; $rb.Content = $e.Short; $rb.Tag = $e.Id
        $rb.Style = $window.FindResource('Seg')
        $rb.ToolTip = $e.Label
        $rb.IsChecked = ($e.Id -eq $script:eng.Id)
        $rb.Add_Checked({ param($s, $ev)
            $script:eng = $script:engines | Where-Object { $_.Id -eq $s.Tag } | Select-Object -First 1
            $script:cfg.Engine = $script:eng.Id; $script:caps = @{}
            Save-Settings; Update-EngineUi; Update-Ui
        })
        [void]$ui.EngineList.Children.Add($rb)
    }
    Update-EngineUi
    Sync-Preset
    Update-Ui
}

function Update-EngineUi {
    $e = $script:eng
    if (-not $e) { return }
    $mainName = if ($e.Main.Codec -eq 'hevc') { "HEVC $($e.Main.Bits)-bit" } else { 'H.264' }
    $av1 = if ($e.Av1.Ok) { "AV1 $($e.Av1.Bits)-bit" } else { 'no AV1' }
    $ui.EngineInfo.Text = "$($e.Label) · $mainName · $av1"
    $ui.HeaderSub.Text = "$($e.Label) · $mainName"
    $ui.RbHevc.Content = if ($e.Main.Codec -eq 'hevc') { 'HEVC · Premiere' } else { 'H.264 · Premiere' }
    if (-not $e.Av1.Ok -and $ui.RbAv1.IsChecked) { $ui.RbHevc.IsChecked = $true }
    if ($e.Id -eq 'cpu' -and [int]$script:cfg.Jobs -gt 1) { $ui.RbJ1.IsChecked = $true }
}

function Get-HwArgs([bool]$gpu) {
    if (-not $gpu) { return '' }
    switch ($script:eng.Id) {
        'nvenc' { return '-hwaccel cuda -hwaccel_output_format cuda -extra_hw_frames 40' }
        'cpu'   { return '' }
        default { return '-hwaccel d3d11va' }
    }
}

function Get-EncodeArgs([bool]$gpu, [bool]$extras) {
    $e = $script:eng
    $q = [int]$script:cfg.CQ
    $useAv1 = ($script:cfg.Codec -eq 'av1') -and $e.Av1.Ok
    $bits = if ($useAv1) { $e.Av1.Bits } else { $e.Main.Bits }
    $isHevc = (-not $useAv1) -and $e.Main.Codec -eq 'hevc'
    $tag = if ($isHevc) { ' -tag:v hvc1' } else { '' }
    $speed = [string]$script:cfg.Speed

    switch ($e.Id) {
        'nvenc' {
            $codec = if ($useAv1) { 'av1_nvenc' } elseif ($isHevc) { 'hevc_nvenc' } else { 'h264_nvenc' }
            switch ($speed) {
                'max'   { $preset = 'p7'; $mp = 'fullres';  $la = 32 }
                'fast'  { $preset = 'p3'; $mp = 'disabled'; $la = 8 }
                default { $preset = 'p5'; $mp = 'qres';     $la = 20 }
            }
            $tune = 'hq'; $extra = ''
            if ($extras -and $codec -ne 'h264_nvenc') {
                if ($speed -eq 'max' -and (Test-Cap $codec 'uhq')) { $tune = 'uhq' }
                if ([int]$script:cfg.Jobs -eq 1 -and (Test-Cap $codec 'split')) { $extra = ' -split_encode_mode 2' }
            }
            $modern = $useAv1 -or $e.Main.BFrames
            if ($script:cfg.Mode -eq 'constant') {
                $rc = "-rc constqp -qp $q"
            } else {
                # Smart: quality target with a very high ceiling, so busy scenes are never starved
                $rc = "-rc vbr -cq $q -b:v 0 -maxrate 400M -bufsize 800M -multipass $mp -spatial-aq 1 -rc-lookahead $la"
                if ($isHevc -and $e.Main.BFrames) { $rc += ' -temporal-aq 1' }
            }
            $bf = if ($isHevc -and $e.Main.BFrames) { ' -bf 3 -b_ref_mode middle' } elseif ($isHevc) { ' -bf 0' } else { '' }
            $pix = if ($bits -eq 10) { 'p010le' } else { if ($gpu) { 'nv12' } else { 'yuv420p' } }
            $fmt = if ($gpu) { "-vf scale_cuda=format=$pix" } else { "-pix_fmt $pix" }
            return "-c:v $codec -preset $preset -tune $tune $rc$extra$bf $fmt$tag"
        }
        'amf' {
            $codec = if ($useAv1) { 'av1_amf' } elseif ($isHevc) { 'hevc_amf' } else { 'h264_amf' }
            $quality = switch ($speed) { 'max' { 'quality' } 'fast' { 'speed' } default { 'balanced' } }
            $qb = if ($codec -ne 'hevc_amf') { " -qp_b $q" } else { '' }
            $pix = if ($bits -eq 10) { 'p010le' } else { 'yuv420p' }
            return "-c:v $codec -quality $quality -rc cqp -qp_i $q -qp_p $q$qb -pix_fmt $pix$tag"
        }
        'qsv' {
            $codec = if ($useAv1) { 'av1_qsv' } elseif ($isHevc) { 'hevc_qsv' } else { 'h264_qsv' }
            $preset = switch ($speed) { 'max' { 'veryslow' } 'fast' { 'veryfast' } default { 'medium' } }
            $pix = if ($bits -eq 10) { 'p010le' } else { 'nv12' }
            return "-c:v $codec -preset $preset -global_quality $q -pix_fmt $pix$tag"
        }
        default {
            if ($useAv1) {
                $preset = switch ($speed) { 'max' { 4 } 'fast' { 8 } default { 6 } }
                return "-c:v libsvtav1 -preset $preset -crf $($q + 8) -pix_fmt yuv420p10le"
            }
            $preset = switch ($speed) { 'max' { 'slow' } 'fast' { 'fast' } default { 'medium' } }
            if ($isHevc) { return "-c:v libx265 -preset $preset -crf $q -pix_fmt yuv420p10le -x265-params log-level=error$tag" }
            return "-c:v libx264 -preset $preset -crf $([math]::Max(0, $q - 3)) -pix_fmt yuv420p"
        }
    }
}

# Attempts, in order: 0 = GPU + extras, 1 = GPU, 2 = GPU + AAC audio, 3 = CPU decode, 4 = CPU decode + AAC
# Transparent videos: ProRes 4444, which keeps the mask and opens in Premiere. H.265 and AV1 would flatten it.
function Get-AlphaArgs($item) {
    $q = [math]::Max(3, [int]$script:cfg.CQ - 13)   # the same slider: 18 is 5, 21 is 8, 25 is 12
    $rgb = if ($item.Alpha -match '^(gbrap|rgba|bgra|argb|abgr)') { ' -vf scale=out_color_matrix=bt709:out_range=tv -colorspace bt709 -color_primaries bt709 -color_trc bt709' } else { '' }
    return "-c:v prores_ks -profile:v 4444 -vendor apl0 -pix_fmt yuva444p10le -alpha_bits 16 -q:v $q$rgb"
}

function Launch-Job($item, [int]$attempt) {
    $gpu = $attempt -le 2
    $extras = $attempt -eq 0
    $aac = ($attempt -eq 2 -or $attempt -eq 4)
    $out = Get-OutPath $item
    foreach ($j in $script:jobs) { if ($j.Out -eq $out) { $out = $out -replace '\.(mp4|mov)$', ' (2).$1' } }
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($out))
    $tmp = $out -replace '\.(mp4|mov)$', '.partial.$1'

    $hw    = if ($item.Alpha) { '' } else { Get-HwArgs $gpu }
    $video = if ($item.Alpha) { Get-AlphaArgs $item } else { Get-EncodeArgs $gpu $extras }
    $audio = if ($aac) { '-c:a aac -b:a 320k' } else { '-c:a copy' }
    $maps = ' -map 0:v:0'
    for ($a = 0; $a -lt $item.AudioTracks; $a++) { $maps += " -map 0:a:$a" }
    $arguments = "-hide_banner -nostdin -loglevel error -y -probesize 200M -analyzeduration 200M $hw -i " + (Q $item.Path) +
                 $maps + ' -map_metadata 0 ' + $video + " $audio" +
                 ' -movflags +faststart -progress pipe:1 -nostats ' + (Q $tmp)

    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $script:ffmpeg; $psi.Arguments = $arguments
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $p = [Diagnostics.Process]::Start($psi)
    $job = @{ Item = $item; Proc = $p; OutTask = $p.StandardOutput.ReadLineAsync(); ErrTask = $p.StandardError.ReadToEndAsync()
              Attempt = $attempt; Out = $out; Tmp = $tmp; Time = 0.0; Speed = 0.0; Args = $arguments }
    [void]$script:jobs.Add($job)
    $item.Progress = 0
    Set-State $item 'Running' 'Starting…' $C_RUN
}

function Remove-Temp([string]$path) {
    for ($k = 0; $k -lt 5; $k++) {
        try { if ([IO.File]::Exists($path)) { [IO.File]::Delete($path) }; return } catch { Start-Sleep -Milliseconds 200 }
    }
}

function Write-FailLog($job, [string]$why, [string]$err) {
    try {
        $dir = Join-Path $env:LOCALAPPDATA 'Shrnk\logs'
        [void][IO.Directory]::CreateDirectory($dir)
        $log = Join-Path $dir ([IO.Path]::GetFileNameWithoutExtension($job.Item.Path) + '.txt')
        $text = "File: $($job.Item.Path)`r`nWhen: $([DateTime]::Now)`r`nProblem: $why`r`nAttempt: $($job.Attempt)`r`n`r`nffmpeg $($job.Args)`r`n`r`n--- FFmpeg output ---`r`n$err"
        [IO.File]::AppendAllText($log, $text + "`r`n`r`n==========`r`n`r`n")
        $job.Item.LogPath = $log
    } catch { }
}

function Complete-Job($job) {
    $script:jobs.Remove($job)
    $item = $job.Item
    $code = $job.Proc.ExitCode
    $err = ''
    try { $err = $job.ErrTask.Result } catch { }
    try { $job.Proc.Dispose() } catch { }

    if ($code -ne 0) {
        Remove-Temp $job.Tmp
        Write-FailLog $job "FFmpeg exited with code $code" $err
        if ($job.Attempt -lt 4) {
            $item.Detail = 'Retrying with a more compatible setup…'
            Launch-Job $item ($job.Attempt + 1)
            return
        }
        $last = ($err -split "`n" | Where-Object { $_.Trim() } | Select-Object -Last 1)
        Set-State $item 'Failed' 'Failed' $C_FAIL
        $msg = if ($last) { "FFmpeg: $($last.Trim())" } else { "FFmpeg exited with code $code" }
        $item.Detail = $msg + ' · double-click for the log'
        $item.Progress = 0
        return
    }

    # Verify before keeping
    try {
        $r = Probe-File $job.Tmp
        $diff = [math]::Abs($r.Duration - $item.Duration)
        $flat = $item.Alpha -and -not $r.Alpha
        if ($flat -or $r.Audio -ne $item.AudioTracks -or ($item.Duration -gt 0 -and $diff -gt 1.5)) {
            Remove-Temp $job.Tmp
            $why = "Result had $($r.Audio) of $($item.AudioTracks) audio tracks, length off by $([math]::Round($diff,1))s"
            if ($flat) { $why = 'Result lost its transparency' }
            Write-FailLog $job $why $err
            if ($job.Attempt -lt 4) {
                $item.Detail = 'Result didn''t match the original, retrying another way…'
                Launch-Job $item ($job.Attempt + 1)
                return
            }
            Set-State $item 'Failed' 'Check failed' $C_FAIL
            $item.Detail = "$why. Discarded · double-click for the log"
            $item.Progress = 0
            return
        }
        if ($item.Alpha -and (New-Object IO.FileInfo $job.Tmp).Length -ge $item.Size) {
            Remove-Temp $job.Tmp
            Set-State $item 'Skipped' 'Already small' $C_SKIP
            $item.Progress = 100
            $item.Detail = "Kept the original: it can't get smaller at this quality and stay transparent"
            return
        }
        [IO.File]::Move($job.Tmp, $job.Out)
    } catch {
        Remove-Temp $job.Tmp
        Set-State $item 'Failed' 'Failed' $C_FAIL
        $item.Detail = "Couldn't finish: $($_.Exception.Message)"
        return
    }

    $item.OutPath = $job.Out
    $outSize = (New-Object IO.FileInfo $job.Out).Length
    $script:savedBytes += ($item.Size - $outSize)
    $pct = [math]::Round(100.0 - ([double]$outSize / [math]::Max([double]1, [double]$item.Size) * 100.0))
    $item.Progress = 100
    Set-State $item 'Done' "$pct% smaller" $C_DONE
    $aacNote = if ($job.Attempt -eq 2 -or $job.Attempt -eq 4) { ' (as AAC)' } else { '' }
    $item.Detail = "$(Fmt-Size $item.Size) → $(Fmt-Size $outSize) · $($item.AudioTracks) audio tracks kept$aacNote$(if ($item.Alpha) { ' · mask kept (MOV)' })"
}

function Fill-Slots {
    $max = if ($script:eng -and $script:eng.Id -eq 'cpu') { 1 } else { [int]$script:cfg.Jobs }
    while ($script:running -and $script:jobs.Count -lt $max) {
        $next = $script:items | Where-Object { $_.State -eq 'Waiting' -or $_.State -eq 'Stopped' } | Select-Object -First 1
        if (-not $next) { break }
        if (-not $next.Probed) { Probe-Item $next; if ($next.State -eq 'Failed') { continue } }
        $out = Get-OutPath $next
        if ([IO.File]::Exists($out)) {
            Set-State $next 'Skipped' 'Already done' $C_SKIP
            $next.Progress = 100
            $next.OutPath = $out
            $next.Detail = "Already compressed: $out"
            continue
        }
        Launch-Job $next 0
    }
    if ($script:running -and $script:jobs.Count -eq 0) { Finish-Run }
}

function Start-Run {
    if (-not ($script:ffmpeg -and $script:ffprobe) -or $script:test -or -not $script:hwReady) { return }
    $pending = @($script:items | Where-Object { $_.State -eq 'Waiting' -or $_.State -eq 'Stopped' })
    if ($pending.Count -eq 0) { return }
    $script:running = $true
    [RC.Native]::KeepAwake($true)
    Update-Ui
}

function Stop-Run {
    $script:running = $false
    foreach ($job in @($script:jobs)) {
        try { $job.Proc.Kill(); $job.Proc.WaitForExit(5000) | Out-Null } catch { }
        try { $job.Proc.Dispose() } catch { }
        Remove-Temp $job.Tmp
        $it = $job.Item
        Set-State $it 'Stopped' 'Stopped' $C_WAIT
        $it.Progress = 0
        $it.Detail = $it.BaseDetail
    }
    $script:jobs.Clear()
    [RC.Native]::KeepAwake($false)
    Update-Ui
}

function Finish-Run {
    $script:running = $false
    [RC.Native]::KeepAwake($false)
    Update-Ui
    try { [System.Media.SystemSounds]::Asterisk.Play() } catch { }
    if (-not $window.IsActive) { $window.TaskbarItemInfo.ProgressState = 'Paused'; $window.TaskbarItemInfo.ProgressValue = 1 }
}

# ------------------------------------------------------------------ 20-second test
$script:test = $null
function Start-Hidden([string]$exe, [string]$arguments) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $exe; $psi.Arguments = $arguments
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $p = [Diagnostics.Process]::Start($psi)
    return @{ Proc = $p; Out = $p.StandardOutput.ReadToEndAsync(); Err = $p.StandardError.ReadToEndAsync() }
}

function Start-Test {
    if ($script:running -or $script:test -or -not $script:ffmpeg -or -not $script:hwReady) { return }
    $item = if ($script:selected -and $script:items.Contains($script:selected)) { $script:selected } else { $null }
    if (-not $item) { $item = $script:items | Where-Object { $_.State -ne 'Failed' } | Select-Object -First 1 }
    if (-not $item) { [void](Show-Msg 'Add a recording first, then click Preview.'); return }
    if (-not $item.Probed) { Probe-Item $item }
    if ($item.Duration -le 0) { return }
    $len = [math]::Min(20, $item.Duration)
    $dir = Join-Path $env:TEMP 'Shrnk'
    [void][IO.Directory]::CreateDirectory($dir)
    $script:test = @{
        Item = $item; Len = $len; Start = [math]::Max(0, $item.Duration / 2 - $len / 2)
        Sample = (Join-Path $dir $(if ($item.Alpha) { 'sample.mov' } else { 'sample.mp4' }))
        Compare = (Join-Path $dir ('Comparison ' + [DateTime]::Now.ToString('HH-mm-ss') + '.mp4'))
        Phase = 'sample'; Attempt = 0; CmpAttempt = 0
    }
    Launch-TestSample
    Update-Ui
}

function Fmt-Num([double]$v) { return $v.ToString('0.###', [Globalization.CultureInfo]::InvariantCulture) }

function Launch-TestSample {
    $t = $script:test
    $gpu = $t.Attempt -eq 0
    $hw = if ($t.Item.Alpha) { '' } else { Get-HwArgs $gpu }
    $video = if ($t.Item.Alpha) { Get-AlphaArgs $t.Item } else { Get-EncodeArgs $gpu $gpu }
    $a = "-hide_banner -nostdin -loglevel error -y $hw -ss $(Fmt-Num $t.Start) -i " + (Q $t.Item.Path) +
         " -t $(Fmt-Num $t.Len) -map 0:v:0 " + $video + ' -an ' + (Q $t.Sample)
    $r = Start-Hidden $script:ffmpeg $a
    $t.Proc = $r.Proc; $t.Err = $r.Err
}

function Launch-TestCompare {
    $t = $script:test
    $enc = if ($t.CmpAttempt -eq 0) { '-c:v h264_nvenc -preset p4 -rc constqp -qp 12' } else { '-c:v libx264 -preset veryfast -crf 10' }
    $filter = '[0:v]format=yuv420p,crop=iw/2:ih:0:0[l];[1:v]format=yuv420p,crop=iw/2:ih:iw/2:0[r];[l][r]hstack=inputs=2[v]'
    $a = "-hide_banner -nostdin -loglevel error -y -ss $(Fmt-Num $t.Start) -i " + (Q $t.Item.Path) + ' -i ' + (Q $t.Sample) +
         " -t $(Fmt-Num $t.Len) -filter_complex `"$filter`" -map [v] $enc -an " + (Q $t.Compare)
    $r = Start-Hidden $script:ffmpeg $a
    $t.Proc = $r.Proc; $t.Err = $r.Err
}

function Step-Test {
    $t = $script:test
    $code = $t.Proc.ExitCode
    $err = ''
    try { $err = $t.Err.Result } catch { }
    try { $t.Proc.Dispose() } catch { }
    $last = ($err -split "`n" | Where-Object { $_.Trim() } | Select-Object -Last 1)

    if ($t.Phase -eq 'sample') {
        if ($code -ne 0) {
            if ($t.Attempt -eq 0) { $t.Attempt = 1; Launch-TestSample; return }
            $script:test = $null; Update-Ui
            [void](Show-Msg "The test encode failed.`n`nFFmpeg: $last")
            return
        }
        $t.Phase = 'compare'
        Launch-TestCompare
        Update-Ui
        return
    }

    if ($code -ne 0 -and $t.CmpAttempt -eq 0) { $t.CmpAttempt = 1; Launch-TestCompare; return }
    $script:test = $null
    Update-Ui
    if ($code -ne 0) {
        [void](Show-Msg "Couldn't build the comparison video.`n`nFFmpeg: $last")
        return
    }
    $sampleBytes = (New-Object IO.FileInfo $t.Sample).Length
    $projected = $sampleBytes / $t.Len * $t.Item.Duration
    $pct = [math]::Round(100.0 - ($projected / [math]::Max([double]1, [double]$t.Item.Size) * 100.0))
    $mbps = [math]::Round($sampleBytes * 8 / $t.Len / 1000000)
    Start-Process -FilePath $t.Compare
    [void](Show-Msg (
        "Playing a split-screen comparison of 20 seconds from the middle of $($t.Item.Name).`n`n" +
        "Left half: original`nRight half: compressed`n`n" +
        "At these settings the whole video would be about $(Fmt-Size $projected) (about $pct% smaller), video at ~$mbps Mbps.`n`n" +
        "Pause on fast motion and grass to judge it. If it looks good, click Compress.") 'Preview ready')
}

function Update-Ui {
    $count = $script:items.Count
    $ui.EmptyText.Visibility = if ($count -eq 0) { 'Visible' } else { 'Collapsed' }
    $ui.ListCard.Visibility = if ($count -eq 0) { 'Collapsed' } else { 'Visible' }
    $ready = [bool]($script:ffmpeg -and $script:ffprobe)
    $hasPending = @($script:items | Where-Object { $_.State -eq 'Waiting' -or $_.State -eq 'Stopped' }).Count -gt 0
    $ui.BtnClear.IsEnabled = (-not $script:running) -and $count -gt 0
    $ui.BtnClear.Visibility = if ($count -gt 0) { 'Visible' } else { 'Collapsed' }
    $ui.RecTitle.Text = if ($count -gt 0) { "Recordings · $count" } else { 'Recordings' }
    $ui.RbOutNext.IsEnabled = -not $script:running; $ui.RbOutCustom.IsEnabled = -not $script:running
    $busy = $script:running -or [bool]$script:test
    foreach ($rb in 'RbMax','RbBal','RbFast','RbJ1','RbJ2','RbJ3','RbSmart','RbConst','RbHevc','RbAv1') { $ui[$rb].IsEnabled = -not $busy }
    $ui.QualitySlider.IsEnabled = -not $busy
    if ($script:eng) {
        if (-not $script:eng.Av1.Ok) { $ui.RbAv1.IsEnabled = $false }
        if ($script:eng.Id -ne 'nvenc') { $ui.RbSmart.IsEnabled = $false; $ui.RbConst.IsEnabled = $false }
        if ($script:eng.Id -eq 'cpu') { $ui.RbJ2.IsEnabled = $false; $ui.RbJ3.IsEnabled = $false }
    }
    foreach ($rb in $ui.EngineList.Children) { $rb.IsEnabled = -not $busy }
    $ready = $ready -and $script:hwReady
    $ui.BtnTest.IsEnabled = $ready -and -not $busy -and $count -gt 0
    $ui.BtnTestText.Text = if ($script:test) { 'Previewing…' } else { 'Preview' }

    $finished = @($script:items | Where-Object { 'Done','Skipped','Failed' -contains $_.State }).Count
    $frac = 0.0
    foreach ($job in $script:jobs) { if ($job.Item.Duration -gt 0) { $frac += [math]::Min(1, $job.Time / $job.Item.Duration) } }
    $overall = if ($count -gt 0) { ($finished + $frac) / $count } else { 0 }

    if ($script:running) {
        $ui.BtnStart.Content = 'Stop'
        $ui.BtnStart.IsEnabled = $true
        # time left: media still to do, divided by how fast it's all going together
        $left = 0.0; $rate = 0.0
        foreach ($job in $script:jobs) { $left += [math]::Max(0, $job.Item.Duration - $job.Time); $rate += $job.Speed }
        foreach ($i in $script:items) { if ($i.State -eq 'Waiting' -or $i.State -eq 'Stopped') { $left += $i.Duration } }
        $eta = if ($rate -gt 0) { " · about $(Fmt-Left ($left / $rate)) left" } else { '' }
        $saved = if ($script:savedBytes -gt 0) { " · saved $(Fmt-Size $script:savedBytes)" } else { '' }
        $ui.SummaryText.Text = "$finished of $count done$eta$saved"
        $ui.OverallBar.Visibility = 'Visible'
        $ui.OverallBar.Value = $overall
        $window.TaskbarItemInfo.ProgressState = 'Normal'
        $window.TaskbarItemInfo.ProgressValue = $overall
    } else {
        $todo = @($script:items | Where-Object { 'Waiting','Stopped','Failed' -contains $_.State }).Count
        $ui.BtnStart.Content = if ($todo -gt 0) { "Compress $todo" } else { 'Compress' }
        $ui.OverallBar.Visibility = 'Collapsed'
        $hasFailed = @($script:items | Where-Object { $_.State -eq 'Failed' }).Count -gt 0
        $ui.BtnStart.IsEnabled = $ready -and ($hasPending -or $hasFailed) -and -not $script:test
        [long]$total = 0; foreach ($i in $script:items) { $total += $i.Size }
        if (-not $script:hwReady -and $script:ffmpeg) { $ui.SummaryText.Text = 'Checking your hardware…' }
        elseif ($script:test) { $ui.SummaryText.Text = "Testing 20 seconds…" }
        elseif ($count -eq 0) { $ui.SummaryText.Text = 'Add recordings to start' }
        elseif ($script:savedBytes -gt 0 -and $todo -eq 0) { $ui.SummaryText.Text = "All done · saved $(Fmt-Size $script:savedBytes)" }
        elseif ($script:savedBytes -gt 0) { $ui.SummaryText.Text = "$count recordings · saved $(Fmt-Size $script:savedBytes)" }
        else { $ui.SummaryText.Text = "$count recordings · $(Fmt-Size $total)" }
        $ui.OverallBar.Value = $overall
        if ($window.TaskbarItemInfo.ProgressState -ne 'Paused') { $window.TaskbarItemInfo.ProgressState = 'None' }
    }
}

function Update-QualityLabel {
    $cq = [int]$ui.QualitySlider.Value
    $desc = if ($cq -le 19) { 'Near-lossless' }
            elseif ($cq -le 23) { 'Visually lossless' }
            elseif ($cq -le 26) { 'Great, smaller' }
            else { 'Good, smallest' }
    $ui.QualityLabel.Text = $desc
    $ui.QualityValue.Text = "$cq"
}

function Update-OutText {
    if ($script:cfg.OutDir) { $ui.OutPathText.Text = $script:cfg.OutDir }
    else { $ui.OutPathText.Text = 'A "Compressed" folder next to each recording' }
}

# ------------------------------------------------------------------ updates
$script:exePath = $env:RC_EXE
$script:appVersion = [version]'0.0'
if ($script:exePath -and [IO.File]::Exists($script:exePath)) {
    try { $script:appVersion = [version]([Diagnostics.FileVersionInfo]::GetVersionInfo($script:exePath).FileVersion) } catch { }
    try { if ([IO.File]::Exists($script:exePath + '.old')) { [IO.File]::Delete($script:exePath + '.old') } } catch { }
} elseif (-not $script:exePath) { $script:exePath = $null }
$script:update = $null
$script:nextUpdateCheck = [DateTime]::MinValue

function Get-DownloadsDir {
    try {
        $p = (New-Object -ComObject Shell.Application).NameSpace('shell:Downloads').Self.Path
        if ($p -and [IO.Directory]::Exists($p)) { return $p }
    } catch { }
    return (Join-Path $env:USERPROFILE 'Downloads')
}

$script:ghRepo = 'astro-paanda/recording-compressor'   # GitHub redirects here if the repo is ever renamed

function Find-GitHubUpdate {
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $req = [Net.HttpWebRequest]::Create("https://api.github.com/repos/$($script:ghRepo)/releases/latest")
        $req.UserAgent = 'Shrnk'; $req.Accept = 'application/vnd.github+json'; $req.Timeout = 6000
        $resp = $req.GetResponse()
        try { $json = (New-Object IO.StreamReader($resp.GetResponseStream())).ReadToEnd() } finally { $resp.Close() }
        $rel = $json | ConvertFrom-Json
        $v = [version](([string]$rel.tag_name).TrimStart('v', 'V'))
        if ($v -le $script:appVersion) { return $null }
        $asset = $rel.assets | Where-Object { $_.name -like '*.zip' } | Select-Object -First 1
        if (-not $asset) { return $null }
        $title = if ($rel.name) { [string]$rel.name } else { "Version $(Fmt-Ver $v)" }
        return @{ Version = $v; Url = [string]$asset.browser_download_url; Title = $title; Source = 'GitHub' }
    } catch { return $null }
}

function Get-ExeFromZip([string]$zip, [string]$dir) {
    [void][IO.Directory]::CreateDirectory($dir)
    $z = [IO.Compression.ZipFile]::OpenRead($zip)
    try {
        $entry = $z.Entries | Where-Object { $_.Name -ieq 'Shrnk.exe' -or $_.Name -ieq 'RecordingCompressor.exe' } | Select-Object -First 1
        if (-not $entry) { return $null }
        $exe = Join-Path $dir 'Shrnk.exe'
        [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $exe, $true)
        return $exe
    } finally { $z.Dispose() }
}

function Find-Update {
    if (-not $script:exePath) { return $null }
    $gh = Find-GitHubUpdate
    if ($gh) { return $gh }
    $dl = Get-DownloadsDir
    if (-not [IO.Directory]::Exists($dl)) { return $null }
    $stage = Join-Path $env:LOCALAPPDATA 'Shrnk\update'
    $best = $null
    foreach ($f in @([IO.Directory]::GetFiles($dl, 'Shrnk*')) + @([IO.Directory]::GetFiles($dl, 'RecordingCompressor*'))) {
        $ext = [IO.Path]::GetExtension($f).ToLower()
        $exe = $null
        try {
            if ($ext -eq '.exe') {
                $exe = $f
            } elseif ($ext -eq '.zip') {
                $z = [IO.Compression.ZipFile]::OpenRead($f)
                try {
                    $entry = $z.Entries | Where-Object { $_.Name -ieq 'Shrnk.exe' -or $_.Name -ieq 'RecordingCompressor.exe' } | Select-Object -First 1
                    if ($entry) {
                        $dir = Join-Path $stage ([IO.Path]::GetFileNameWithoutExtension($f))
                        [void][IO.Directory]::CreateDirectory($dir)
                        $exe = Join-Path $dir 'Shrnk.exe'
                        [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $exe, $true)
                    }
                } finally { $z.Dispose() }
            }
            if (-not $exe) { continue }
            $v = [version]([Diagnostics.FileVersionInfo]::GetVersionInfo($exe).FileVersion)
            if ($v -gt $script:appVersion -and (-not $best -or $v -gt $best.Version)) {
                $best = @{ Version = $v; Exe = $exe; Source = $f }
            }
        } catch { }
    }
    return $best
}

function Fmt-Ver($v) { return "$($v.Major).$($v.Minor)" + $(if ($v.Build -gt 0) { ".$($v.Build)" } else { '' }) }

function Check-Updates([bool]$manual) {
    $script:nextUpdateCheck = [DateTime]::Now.AddMinutes(30)
    $script:update = Find-Update
    if ($script:update) {
        $ui.UpdateText.Text = if ($script:update.Source -eq 'GitHub') {
            "Update available: $($script:update.Title) (you have $(Fmt-Ver $script:appVersion))."
        } else {
            "Version $(Fmt-Ver $script:update.Version) is in your Downloads folder (you have $(Fmt-Ver $script:appVersion))."
        }
        $ui.UpdateBanner.Visibility = 'Visible'
    } else {
        $ui.UpdateBanner.Visibility = 'Collapsed'
        if ($manual) {
            $msg = if ($script:exePath) {
                "You're on the latest version ($(Fmt-Ver $script:appVersion))."
            } else { 'Updates only work when the app is opened from Shrnk.exe.' }
            [void](Show-Msg $msg)
        }
    }
}

function Install-Update {
    if (-not $script:update) { return }
    if ($script:running -or $script:test) {
        [void](Show-Msg 'Stop or finish the current compressing first, then install the update.')
        return
    }
    if ($script:update.Source -eq 'GitHub' -and -not $script:update.Exe) {
        try {
            $ui.UpdateText.Text = 'Downloading the update…'
            [System.Windows.Forms.Application]::DoEvents()
            $dir = Join-Path $env:LOCALAPPDATA ('Shrnk\update\' + (Fmt-Ver $script:update.Version))
            [void][IO.Directory]::CreateDirectory($dir)
            $zip = Join-Path $dir 'Shrnk.zip'
            $wc = New-Object Net.WebClient
            $wc.Headers.Add('User-Agent', 'Shrnk')
            $wc.DownloadFile($script:update.Url, $zip)
            $newExe = Get-ExeFromZip $zip $dir
            if (-not $newExe) { throw 'The download did not contain the app' }
            $got = [version]([Diagnostics.FileVersionInfo]::GetVersionInfo($newExe).FileVersion)
            if ($got -le $script:appVersion) { throw "The download is version $(Fmt-Ver $got), not newer" }
            $script:update.Exe = $newExe
        } catch {
            $ui.UpdateText.Text = "Update available: $($script:update.Title)"
            [void](Show-Msg "Couldn't download the update: $($_.Exception.Message)")
            return
        }
    }
    $exe = $script:exePath
    if (-not $exe -or -not [IO.File]::Exists($exe)) {
        $exe = Join-Path $env:LOCALAPPDATA 'Programs\Shrnk\Shrnk.exe'
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($exe))
    }
    $old = $exe + '.old'
    try {
        if ([IO.File]::Exists($old)) { [IO.File]::Delete($old) }
        if ([IO.File]::Exists($exe)) { [IO.File]::Move($exe, $old) }
        [IO.File]::Copy($script:update.Exe, $exe, $true)
    } catch {
        try { if (-not [IO.File]::Exists($exe) -and [IO.File]::Exists($old)) { [IO.File]::Move($old, $exe) } } catch { }
        [void](Show-Msg "Couldn't install the update: $($_.Exception.Message)")
        return
    }
    Save-Settings
    Start-Process -FilePath $exe
    $window.Close()
}

# ------------------------------------------------------------------ timer loop
$script:tickError = $false
$timer = New-Object System.Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromMilliseconds(250)
$timer.Add_Tick({
    try {
        if ($script:installProc -and $script:installProc.HasExited) {
            $script:installProc = $null
            Refresh-Tools
            if ($ui.Banner.Visibility -eq 'Visible') {
                $ui.BannerText.Text = "FFmpeg still wasn't found. If the installer finished, close and reopen this app."
                $ui.BtnInstall.IsEnabled = $true
            }
        }

        if ($script:cfg.WatchDir -and $script:ffmpeg -and [DateTime]::Now -ge $script:nextScan) { Scan-Watch }

        # Read file details one per tick, so the window never freezes
        if ($script:ffprobe) {
            $unprobed = $script:items | Where-Object { -not $_.Probed -and $_.State -eq 'Waiting' } | Select-Object -First 1
            if ($unprobed) { Probe-Item $unprobed; Update-Ui }
        }

        if (-not $script:hwReady -and $script:probeQueue.Count -gt 0) { Step-HardwareProbe; return }
        if ($script:test -and $script:test.Proc.HasExited) { Step-Test }
        if (-not $script:running -and [DateTime]::Now -ge $script:nextUpdateCheck) { Check-Updates $false }

        if (-not $script:running) { return }

        foreach ($job in @($script:jobs)) {
            while ($job.OutTask -and $job.OutTask.IsCompleted) {
                $line = $job.OutTask.Result
                if ($null -eq $line) { $job.OutTask = $null; break }
                if ($line -match '^out_time_us=(\d+)') { $job.Time = [double]$matches[1] / 1000000 }
                elseif ($line -match '^speed=\s*([\d.]+)x') { $job.Speed = [double]::Parse($matches[1], [Globalization.CultureInfo]::InvariantCulture) }
                $job.OutTask = $job.Proc.StandardOutput.ReadLineAsync()
            }
            $item = $job.Item
            if ($item.Duration -gt 0) {
                $pct = [math]::Min(100, $job.Time / $item.Duration * 100)
                $item.Progress = $pct
                $item.Status = ('{0:N0}%' -f $pct)
                if ($job.Speed -gt 0) {
                    $left = ($item.Duration - $job.Time) / $job.Speed
                    $item.Detail = ('{0:N1}x speed · about {1} left · {2}' -f $job.Speed, (Fmt-Time $left), $item.BaseDetail)
                }
            }
            if ($job.Proc.HasExited -and -not $job.OutTask) { Complete-Job $job }
        }
        Fill-Slots
        Update-Ui
    } catch {
        if (-not $script:tickError) {
            $script:tickError = $true
            Stop-Run
            Show-Error $_
            $script:tickError = $false
        }
    }
})

# ------------------------------------------------------------------ events
function Safe([scriptblock]$sb) { try { & $sb } catch { Show-Error $_ } }

$window.Add_SourceInitialized({ Dark-Title $window })

# the settings sit two across when there's room, one under the other when there isn't
$script:across = 0
function Set-Fields {
    $n = if ($ui.Fields.ActualWidth -ge 600) { 2 } else { 1 }
    if ($n -eq $script:across) { return }
    $script:across = $n; $i = 0
    foreach ($f in $ui.Fields.Children) {
        $row = [math]::Floor($i / $n)
        [System.Windows.Controls.Grid]::SetRow($f, $row)
        [System.Windows.Controls.Grid]::SetColumn($f, 2 * ($i % $n))
        [System.Windows.Controls.Grid]::SetColumnSpan($f, $(if ($n -eq 1) { 3 } else { 1 }))
        $f.Margin = New-Object System.Windows.Thickness 0, $(if ($row -gt 0) { 16 } else { 0 }), 0, 0
        $i++
    }
}
$ui.Fields.Add_SizeChanged({ Set-Fields })

# text that ends in an ellipsis has all of itself in a tooltip; text that fits doesn't need one
[System.Windows.EventManager]::RegisterClassHandler([System.Windows.Controls.TextBlock], [System.Windows.FrameworkElement]::ToolTipOpeningEvent, [System.Windows.Controls.ToolTipEventHandler]{ param($s, $e)
    if ($s.TextTrimming -eq 'None' -or $s.ToolTip -ne $s.Text) { return }
    $m = New-Object System.Windows.Controls.TextBlock
    $m.Text = $s.Text; $m.FontFamily = $s.FontFamily; $m.FontSize = $s.FontSize; $m.FontWeight = $s.FontWeight
    $m.Measure((New-Object System.Windows.Size ([double]::PositiveInfinity), ([double]::PositiveInfinity)))
    if ($m.DesiredSize.Width -le $s.ActualWidth + 0.5) { $e.Handled = $true }
})
$window.Add_Activated({
    if ($window.TaskbarItemInfo.ProgressState -eq 'Paused') { $window.TaskbarItemInfo.ProgressState = 'None' }
})

$window.Add_DragOver({ param($s, $e)
    if ($e.Data.GetDataPresent([Windows.DataFormats]::FileDrop)) { $e.Effects = 'Copy' } else { $e.Effects = 'None' }
    $e.Handled = $true
})
$window.Add_DragEnter({ $ui.DropRect.Visibility = 'Visible' })
$window.Add_DragLeave({ $ui.DropRect.Visibility = 'Hidden' })
$window.Add_Drop({ param($s, $e)
    $ui.DropRect.Visibility = 'Hidden'
    Safe { Add-Paths ([string[]]$e.Data.GetData([Windows.DataFormats]::FileDrop)) }
})

$ui.BtnAddFiles.Add_Click({ Safe {
    $dlg = New-Object Microsoft.Win32.OpenFileDialog
    $dlg.Multiselect = $true
    $dlg.Filter = 'Video recordings|*.mp4;*.mkv;*.mov;*.flv;*.mxf|All files|*.*'
    if ($dlg.ShowDialog($window)) { Add-Paths $dlg.FileNames }
} })
$ui.BtnAddFolder.Add_Click({ Safe {
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = 'Choose a folder of recordings'
    if ($dlg.ShowDialog() -eq 'OK') { Add-Paths @($dlg.SelectedPath) }
} })

$ui.QualitySlider.Value = $script:cfg.CQ
Update-QualityLabel
$ui.QualitySlider.Add_ValueChanged({ $script:cfg.CQ = [int]$ui.QualitySlider.Value; Update-QualityLabel; Save-Settings; Sync-Preset })

if ($script:cfg.Codec -eq 'av1') { $ui.RbAv1.IsChecked = $true } else { $ui.RbHevc.IsChecked = $true }
$ui.RbHevc.Add_Checked({ $script:cfg.Codec = 'hevc'; Save-Settings; Sync-Preset })
$ui.RbAv1.Add_Checked({ $script:cfg.Codec = 'av1'; Save-Settings; Sync-Preset })

switch ($script:cfg.Speed) { 'max' { $ui.RbMax.IsChecked = $true } 'fast' { $ui.RbFast.IsChecked = $true } default { $ui.RbBal.IsChecked = $true } }
$ui.RbMax.Add_Checked({ $script:cfg.Speed = 'max'; Save-Settings; Sync-Preset })
$ui.RbBal.Add_Checked({ $script:cfg.Speed = 'balanced'; Save-Settings; Sync-Preset })
$ui.RbFast.Add_Checked({ $script:cfg.Speed = 'fast'; Save-Settings; Sync-Preset })

$ui["RbJ$([int]$script:cfg.Jobs)"].IsChecked = $true
$ui.RbJ1.Add_Checked({ $script:cfg.Jobs = 1; Save-Settings })
$ui.RbJ2.Add_Checked({ $script:cfg.Jobs = 2; Save-Settings })
$ui.RbJ3.Add_Checked({ $script:cfg.Jobs = 3; Save-Settings })

if ($script:cfg.OutDir) { $ui.RbOutCustom.IsChecked = $true } else { $ui.RbOutNext.IsChecked = $true }
Update-OutText
$ui.RbOutNext.Add_Click({ $script:cfg.OutDir = ''; Update-OutText; Save-Settings })
$ui.RbOutCustom.Add_Click({ Safe {
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = 'Where should compressed videos go?'
    if ($dlg.ShowDialog() -eq 'OK') { $script:cfg.OutDir = $dlg.SelectedPath }
    elseif (-not $script:cfg.OutDir) { $ui.RbOutNext.IsChecked = $true }
    Update-OutText; Save-Settings
} })

Update-WatchUi
$ui.BtnWatch.Add_Click({ Safe {
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = 'Folder to compress automatically (subfolders included)'
    if ($script:cfg.WatchDir) { $dlg.SelectedPath = $script:cfg.WatchDir }
    if ($dlg.ShowDialog() -eq 'OK') {
        $script:cfg.WatchDir = $dlg.SelectedPath
        Save-Settings; Update-WatchUi
        if ($script:ffmpeg) { Scan-Watch }
    }
} })
$ui.BtnWatchOff.Add_Click({ $script:cfg.WatchDir = ''; Save-Settings; Update-WatchUi })

switch ($script:cfg.Mode) { 'constant' { $ui.RbConst.IsChecked = $true } default { $ui.RbSmart.IsChecked = $true } }
$ui.RbSmart.Add_Checked({ $script:cfg.Mode = 'smart'; Save-Settings; Sync-Preset })
$ui.RbConst.Add_Checked({ $script:cfg.Mode = 'constant'; Save-Settings; Sync-Preset })
$ui.BtnTest.Add_Click({ Safe { Start-Test } })
$ui.VersionText.Text = if ($script:exePath) { "v$(Fmt-Ver $script:appVersion)" } else { 'dev' }
$ui.BtnUpdates.Add_Click({ Safe { Check-Updates $true } })
$ui.BtnInstallUpdate.Add_Click({ Safe { Install-Update } })

# ------------------------------------------------------------------ presets
$Presets = [ordered]@{
    best     = @{ CQ = 18; Speed = 'max';      Mode = 'constant' }
    balanced = @{ CQ = 21; Speed = 'balanced'; Mode = 'smart' }
    small    = @{ CQ = 25; Speed = 'balanced'; Mode = 'smart' }
}
$script:presetBusy = $false
function Sync-Preset {
    if ($script:presetBusy) { return }
    $script:presetBusy = $true
    try {
        $nv = (-not $script:eng) -or $script:eng.Id -eq 'nvenc'
        $match = $null
        foreach ($k in $Presets.Keys) {
            $p = $Presets[$k]
            if ([int]$script:cfg.CQ -eq $p.CQ -and $script:cfg.Speed -eq $p.Speed -and (-not $nv -or $script:cfg.Mode -eq $p.Mode)) { $match = $k; break }
        }
        $ui.RbPBest.IsChecked = ($match -eq 'best'); $ui.RbPBal.IsChecked = ($match -eq 'balanced'); $ui.RbPSmall.IsChecked = ($match -eq 'small')
        $speedName = switch ($script:cfg.Speed) { 'max' { 'max-quality speed' } 'fast' { 'fast speed' } default { 'balanced speed' } }
        $fmt = if ($script:cfg.Codec -eq 'av1') { 'AV1' } else { 'HEVC' }
        $prefix = if ($match) { '' } else { 'Custom · ' }
        $ui.PresetNote.Text = "${prefix}Quality $($script:cfg.CQ) · $speedName · $fmt"
    } finally { $script:presetBusy = $false }
}
function Apply-Preset([string]$k) {
    if ($script:presetBusy) { return }
    $p = $Presets[$k]
    $script:presetBusy = $true
    try {
        $ui.QualitySlider.Value = $p.CQ
        switch ($p.Speed) { 'max' { $ui.RbMax.IsChecked = $true } 'fast' { $ui.RbFast.IsChecked = $true } default { $ui.RbBal.IsChecked = $true } }
        if ($p.Mode -eq 'constant') { $ui.RbConst.IsChecked = $true } else { $ui.RbSmart.IsChecked = $true }
    } finally { $script:presetBusy = $false }
    Save-Settings; Sync-Preset
}
$ui.RbPBest.Add_Checked({ Apply-Preset 'best' })
$ui.RbPBal.Add_Checked({ Apply-Preset 'balanced' })
$ui.RbPSmall.Add_Checked({ Apply-Preset 'small' })

# Customize shows the detailed settings; it remembers whether they were open
function Set-AdvOpen([bool]$open) {
    $ui.AdvPanel.Visibility = if ($open) { 'Visible' } else { 'Collapsed' }
    $ui.BtnCustomize.Content = if ($open) { 'Done' } else { 'Customize' }
    $script:cfg.ShowAdv = $open
}
Set-AdvOpen ([bool]$script:cfg.ShowAdv)
$ui.BtnCustomize.Add_Click({ Set-AdvOpen ($ui.AdvPanel.Visibility -ne 'Visible'); Save-Settings })
$ui.BtnAddMore.Add_Click({ $ui.BtnAddFiles.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))) })
Sync-Preset

$ui.BtnStart.Add_Click({ Safe {
    if ($script:running) { Stop-Run; return }
    # A manual Start also retries anything that failed before
    foreach ($i in $script:items) { if ($i.State -eq 'Failed') { Set-State $i 'Waiting' 'Queued' $C_WAIT; $i.Progress = 0; $i.Detail = $i.BaseDetail; $i.Probed = $false } }
    Update-Ui
    Start-Run
} })
$ui.BtnClear.Add_Click({ Safe { if (-not $script:running) { $script:items.Clear(); $script:selected = $null; $script:savedBytes = 0; Update-Ui } } })

$ui.BtnInstall.Add_Click({ Safe {
    try {
        $script:installProc = Start-Process winget -ArgumentList 'install --id Gyan.FFmpeg -e --accept-source-agreements --accept-package-agreements' -PassThru
        $ui.BtnInstall.IsEnabled = $false
        $ui.BannerText.Text = 'Installing FFmpeg… a window shows the progress. This banner disappears when it finishes.'
    } catch {
        $ui.BannerText.Text = "Couldn't start the installer. Open a terminal and run:  winget install Gyan.FFmpeg   then reopen this app."
    }
} })

$ui.Queue.Add_PreviewMouseLeftButtonDown({ param($s, $e) Safe {
    $item = $e.OriginalSource.DataContext
    if (-not ($item -is [RC.QueueItem])) { return }
    foreach ($i in $script:items) { if ($i.Selected -and $i -ne $item) { $i.Selected = $false } }
    $item.Selected = $true; $script:selected = $item
    if ($e.ClickCount -lt 2) { return }
    Show-Item $item
} })

function Show-Item($item) {
    if ($item.State -eq 'Failed' -and $item.LogPath -and [IO.File]::Exists($item.LogPath)) { Start-Process notepad.exe -ArgumentList (Q $item.LogPath); return }
    $target = $item.Path
    if (($item.State -eq 'Done' -or $item.State -eq 'Skipped') -and $item.OutPath) { $target = $item.OutPath }
    if ([IO.File]::Exists($target)) { Start-Process explorer.exe -ArgumentList ('/select,' + (Q $target)) }
}
function Remove-Item2($item) {
    if (-not $item -or $item.State -eq 'Running') { return }
    [void]$script:items.Remove($item)
    if ($script:selected -eq $item) { $script:selected = $null }
    Update-Ui
}
# the buttons on each row
$ui.Queue.AddHandler([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent, [System.Windows.RoutedEventHandler]{ param($s, $e) Safe {
    $btn = $e.OriginalSource
    $item = $btn.DataContext
    if (-not ($item -is [RC.QueueItem])) { return }
    switch ([string]$btn.Tag) { 'show' { Show-Item $item } 'remove' { Remove-Item2 $item } }
    $e.Handled = $true
} })

# keys: Ctrl+O add files, Delete remove the picked one, Ctrl+Enter start or stop
$window.Add_PreviewKeyDown({ param($s, $e) Safe {
    $ctrl = ([System.Windows.Input.Keyboard]::Modifiers -band [System.Windows.Input.ModifierKeys]::Control) -ne 0
    if ($ctrl -and $e.Key -eq 'O') { $ui.BtnAddMore.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))); $e.Handled = $true }
    elseif ($ctrl -and $e.Key -eq 'Return' -and $ui.BtnStart.IsEnabled) { $ui.BtnStart.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))); $e.Handled = $true }
    elseif ($e.Key -eq 'Delete' -and $script:selected -and -not ($e.OriginalSource -is [System.Windows.Controls.Primitives.TextBoxBase])) { Remove-Item2 $script:selected; $e.Handled = $true }
} })

# never open bigger than the screen (at 150% or 200% scaling there's less room than it sounds)
$wa = [System.Windows.SystemParameters]::WorkArea
$window.Width = [math]::Max($window.MinWidth, [math]::Min($window.Width, $wa.Width)); $window.Height = [math]::Max($window.MinHeight, [math]::Min($window.Height, $wa.Height))
# open where it was last time, if that's still on a screen
if ($script:cfg.Win) {
    $w = $script:cfg.Win
    $vs = [System.Windows.SystemParameters]
    if ($w.W -ge 400 -and $w.H -ge 500 -and $w.L -ge $vs::VirtualScreenLeft - 50 -and $w.T -ge $vs::VirtualScreenTop - 20 -and
        $w.L + 100 -le $vs::VirtualScreenLeft + $vs::VirtualScreenWidth -and $w.T + 100 -le $vs::VirtualScreenTop + $vs::VirtualScreenHeight) {
        $window.WindowStartupLocation = 'Manual'
        $window.Left = $w.L; $window.Top = $w.T; $window.Width = $w.W; $window.Height = $w.H
    }
}

$window.Add_Closing({ param($s, $e)
    if ($script:running) {
        $r = Show-Msg 'A video is still compressing. Stop and close?' '' $true
        if ($r -ne 'Yes') { $e.Cancel = $true; return }
        Stop-Run
    }
    if ($script:test) { try { $script:test.Proc.Kill() } catch { } }
    if ($window.WindowState -eq 'Normal') { $script:cfg.Win = @{ L = $window.Left; T = $window.Top; W = $window.Width; H = $window.Height } }
    Save-Settings
})

# ------------------------------------------------------------------ go
Refresh-Tools
$timer.Start()
$ErrorActionPreference = 'Continue'
$window.ShowDialog() | Out-Null
$timer.Stop()
[RC.Native]::KeepAwake($false)

} catch {
    Show-Error $_
}
