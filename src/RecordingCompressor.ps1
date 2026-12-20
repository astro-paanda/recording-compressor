# Recording Compressor - a small Windows app that shrinks OBS recordings with NVENC.
# Keeps every audio track (copied bit-for-bit), never touches the originals.
# Launch with "Recording Compressor.bat".

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms, System.IO.Compression, System.IO.Compression.FileSystem

function Show-Error($err) {
    $msg = "$err"
    if ($err.InvocationInfo) { $msg += "`n`n" + $err.InvocationInfo.PositionMessage }
    [System.Windows.MessageBox]::Show($msg, 'Recording Compressor - error', 'OK', 'Error') | Out-Null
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
        private string _brush = "#8A8A99"; public string StatusBrush { get { return _brush; } set { _brush = value; Raise("StatusBrush"); } }
        private double _progress;    public double Progress    { get { return _progress; } set { _progress = value; Raise("Progress"); } }
        public string Path = "";
        public string State = "Waiting";
        public bool Probed;
        public double Duration;
        public int AudioTracks;
        public long Size;
        public string BaseDetail = "";
        public string OutPath = "";
        public string LogPath = "";
    }
    public static class Native {
        [DllImport("dwmapi.dll")] private static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int value, int size);
        [DllImport("kernel32.dll")] private static extern uint SetThreadExecutionState(uint flags);
        public static void DarkTitleBar(IntPtr h, int captionColor) {
            try { int on = 1; DwmSetWindowAttribute(h, 20, ref on, 4); DwmSetWindowAttribute(h, 35, ref captionColor, 4); } catch { }
        }
        public static void KeepAwake(bool on) { SetThreadExecutionState(on ? 0x80000001u : 0x80000000u); }
        [DllImport("shell32.dll", CharSet = CharSet.Unicode)] private static extern int SetCurrentProcessExplicitAppUserModelID(string id);
        public static void SetAppId(string id) { try { SetCurrentProcessExplicitAppUserModelID(id); } catch { } }
    }
}
'@

# ------------------------------------------------------------------ UI layout
[xml]$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Recording Compressor" Width="900" Height="940" MinWidth="720" MinHeight="760"
        Background="#111111" Foreground="#EDEDEB" FontFamily="Segoe UI Variable Text, Segoe UI" FontSize="13"
        AllowDrop="True" WindowStartupLocation="CenterScreen" UseLayoutRounding="True" TextOptions.TextFormattingMode="Ideal">
  <Window.Resources>
    <!-- Ricochet 33 tokens: one warm neutral grey in steps of lightness, one blue for what's picked and the main action -->
    <SolidColorBrush x:Key="Bg" Color="#111111"/>
    <SolidColorBrush x:Key="Card" Color="#191918"/>
    <SolidColorBrush x:Key="Card2" Color="#20201F"/>
    <SolidColorBrush x:Key="Card3" Color="#2A2A28"/>
    <SolidColorBrush x:Key="Line" Color="#0FFFFFFA"/>
    <SolidColorBrush x:Key="Line2" Color="#17FFFFFA"/>
    <SolidColorBrush x:Key="Line3" Color="#29FFFFFA"/>
    <SolidColorBrush x:Key="Text" Color="#EDEDEB"/>
    <SolidColorBrush x:Key="Muted" Color="#A8A8A3"/>
    <SolidColorBrush x:Key="Faint" Color="#8A8A85"/>
    <SolidColorBrush x:Key="AccentBrush" Color="#3E86F7"/>
    <SolidColorBrush x:Key="Accent2" Color="#2F74EE"/>
    <SolidColorBrush x:Key="AccentText" Color="#8AB6FF"/>
    <SolidColorBrush x:Key="WellBrush" Color="#4D000000"/>
    <SolidColorBrush x:Key="WellEdge" Color="#0DFFFFFF"/>
    <SolidColorBrush x:Key="Pick" Color="#21FFFFFF"/>
    <SolidColorBrush x:Key="Wash" Color="#14FFFFFF"/>
    <FontFamily x:Key="Mono">Consolas</FontFamily>

    <Style TargetType="TextBlock">
      <Setter Property="TextOptions.TextRenderingMode" Value="ClearType"/>
    </Style>

    <!-- secondary: a quiet wash pill -->
    <Style TargetType="Button">
      <Setter Property="Foreground" Value="{StaticResource Text}"/>
      <Setter Property="Background" Value="{StaticResource Wash}"/>
      <Setter Property="Padding" Value="16,0"/>
      <Setter Property="Height" Value="34"/>
      <Setter Property="FontSize" Value="12.5"/>
      <Setter Property="FontWeight" Value="Medium"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="b" Background="{TemplateBinding Background}" CornerRadius="17" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Opacity" Value="0.86"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="b" Property="RenderTransform"><Setter.Value><ScaleTransform ScaleX="0.97" ScaleY="0.97"/></Setter.Value></Setter><Setter TargetName="b" Property="RenderTransformOrigin" Value="0.5,0.5"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.38"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <!-- the main action: the one blue -->
    <Style x:Key="Accent" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Background" Value="{StaticResource AccentBrush}"/>
      <Setter Property="Foreground" Value="White"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
    </Style>

    <Style x:Key="Dock" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Height" Value="40"/>
      <Setter Property="Padding" Value="18,0"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="b" Background="{TemplateBinding Background}" CornerRadius="20" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Opacity" Value="0.86"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.38"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="DockAccent" TargetType="Button" BasedOn="{StaticResource Dock}">
      <Setter Property="Background" Value="{StaticResource AccentBrush}"/>
      <Setter Property="Foreground" Value="White"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
    </Style>

    <!-- segmented picker: a dark well with a soft white thumb under the picked one -->
    <Style x:Key="Well" TargetType="Border">
      <Setter Property="Background" Value="{StaticResource WellBrush}"/>
      <Setter Property="BorderBrush" Value="{StaticResource WellEdge}"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="CornerRadius" Value="17"/>
      <Setter Property="Padding" Value="3"/>
      <Setter Property="HorizontalAlignment" Value="Left"/>
    </Style>
    <Style x:Key="Seg" TargetType="RadioButton">
      <Setter Property="Foreground" Value="{StaticResource Faint}"/>
      <Setter Property="FontSize" Value="12.5"/>
      <Setter Property="FontWeight" Value="Medium"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RadioButton">
            <Border x:Name="b" Background="Transparent" CornerRadius="14" Padding="12,0" MinHeight="28">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter Property="Foreground" Value="{StaticResource Muted}"/></Trigger>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="b" Property="Background" Value="{StaticResource Pick}"/>
                <Setter TargetName="b" Property="Effect"><Setter.Value><DropShadowEffect BlurRadius="3" ShadowDepth="1" Direction="270" Opacity="0.4"/></Setter.Value></Setter>
                <Setter Property="Foreground" Value="{StaticResource Text}"/>
                <Setter Property="FontWeight" Value="SemiBold"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.45"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="Label" TargetType="TextBlock">
      <Setter Property="Foreground" Value="{StaticResource Faint}"/>
      <Setter Property="FontSize" Value="11.5"/>
      <Setter Property="FontWeight" Value="Medium"/>
      <Setter Property="Margin" Value="2,0,0,7"/>
    </Style>

    <Style TargetType="ProgressBar">
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ProgressBar">
            <Grid>
              <Border CornerRadius="2" Background="#14FFFFFF"/>
              <Border x:Name="PART_Track"/>
              <Border x:Name="PART_Indicator" CornerRadius="2" Background="{TemplateBinding Foreground}" HorizontalAlignment="Left"/>
            </Grid>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- slider: Ricochet's play rail (white fill on a faint rail, white knob) -->
    <Style TargetType="Slider">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Slider">
            <Grid Height="24">
              <Border Height="4" CornerRadius="2" Background="#38FFFFFF" VerticalAlignment="Center"/>
              <Track x:Name="PART_Track">
                <Track.DecreaseRepeatButton>
                  <RepeatButton Command="Slider.DecreaseLarge" Focusable="False">
                    <RepeatButton.Template>
                      <ControlTemplate TargetType="RepeatButton">
                        <Border Background="Transparent"><Border Height="4" CornerRadius="2" Background="White" VerticalAlignment="Center"/></Border>
                      </ControlTemplate>
                    </RepeatButton.Template>
                  </RepeatButton>
                </Track.DecreaseRepeatButton>
                <Track.IncreaseRepeatButton>
                  <RepeatButton Command="Slider.IncreaseLarge" Focusable="False">
                    <RepeatButton.Template>
                      <ControlTemplate TargetType="RepeatButton"><Border Background="Transparent"/></ControlTemplate>
                    </RepeatButton.Template>
                  </RepeatButton>
                </Track.IncreaseRepeatButton>
                <Track.Thumb>
                  <Thumb Width="18" Height="18">
                    <Thumb.Template>
                      <ControlTemplate TargetType="Thumb">
                        <Ellipse Fill="White"><Ellipse.Effect><DropShadowEffect BlurRadius="6" ShadowDepth="2" Direction="270" Opacity="0.35"/></Ellipse.Effect></Ellipse>
                      </ControlTemplate>
                    </Thumb.Template>
                  </Thumb>
                </Track.Thumb>
              </Track>
            </Grid>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style TargetType="ScrollBar">
      <Setter Property="Width" Value="6"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ScrollBar">
            <Track x:Name="PART_Track" IsDirectionReversed="True">
              <Track.Thumb>
                <Thumb>
                  <Thumb.Template>
                    <ControlTemplate TargetType="Thumb"><Border CornerRadius="3" Background="#29FFFFFA"/></ControlTemplate>
                  </Thumb.Template>
                </Thumb>
              </Track.Thumb>
            </Track>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
  </Window.Resources>

  <Grid Margin="20,18,20,16">
    <Grid.RowDefinitions>
      <RowDefinition Height="Auto"/>
      <RowDefinition Height="Auto"/>
      <RowDefinition Height="Auto"/>
      <RowDefinition Height="Auto"/>
      <RowDefinition Height="*"/>
      <RowDefinition Height="Auto"/>
    </Grid.RowDefinitions>

    <!-- header -->
    <DockPanel Grid.Row="0" Margin="2,0,0,14">
      <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
        <TextBlock x:Name="VersionText" Foreground="{StaticResource Faint}" FontSize="11" FontFamily="{DynamicResource Mono}" VerticalAlignment="Center" Margin="0,0,10,0"/>
        <Button x:Name="BtnUpdates" Content="Check for updates" Height="28" Padding="12,0" FontSize="11.5"/>
      </StackPanel>
      <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
        <Image x:Name="LogoImage" Width="28" Height="28" Margin="0,0,10,0" VerticalAlignment="Center"/>
        <StackPanel VerticalAlignment="Center">
          <TextBlock Text="Recording Compressor" FontSize="16" FontWeight="SemiBold" Foreground="{StaticResource Text}"/>
          <TextBlock Text="Hardware-accelerated  ·  every audio track kept  ·  originals never touched" FontSize="11.5" Foreground="{StaticResource Faint}" Margin="0,1,0,0"/>
        </StackPanel>
      </StackPanel>
    </DockPanel>

    <!-- notices -->
    <StackPanel Grid.Row="1">
      <Border x:Name="UpdateBanner" Background="#1A3E86F7" BorderBrush="#663E86F7" BorderThickness="1" CornerRadius="14" Padding="14,10" Margin="0,0,0,10" Visibility="Collapsed">
        <DockPanel>
          <Button x:Name="BtnInstallUpdate" DockPanel.Dock="Right" Content="Install &amp; restart" Style="{StaticResource Accent}" Margin="12,0,0,0"/>
          <TextBlock x:Name="UpdateText" VerticalAlignment="Center" TextWrapping="Wrap" Foreground="{StaticResource AccentText}"/>
        </DockPanel>
      </Border>
      <Border x:Name="Banner" Background="#1FF0B43C" BorderBrush="#52F0B43C" BorderThickness="1" CornerRadius="14" Padding="14,10" Margin="0,0,0,10" Visibility="Collapsed">
        <DockPanel>
          <Button x:Name="BtnInstall" DockPanel.Dock="Right" Content="Install FFmpeg" Style="{StaticResource Accent}" Margin="12,0,0,0"/>
          <TextBlock x:Name="BannerText" VerticalAlignment="Center" TextWrapping="Wrap" Foreground="#F6D38E"
                     Text="FFmpeg isn't installed yet. It's free and does the actual compressing."/>
        </DockPanel>
      </Border>
    </StackPanel>

    <!-- drop well -->
    <Grid Grid.Row="2" Height="120" Margin="0,0,0,12">
      <Rectangle x:Name="DropRect" RadiusX="16" RadiusY="16" Stroke="#0DFFFFFF" StrokeThickness="1" Fill="#4D000000"/>
      <StackPanel VerticalAlignment="Center" HorizontalAlignment="Center">
        <TextBlock Text="Drop recordings or folders here" FontSize="13.5" FontWeight="SemiBold" HorizontalAlignment="Center" Foreground="{StaticResource Text}"/>
        <TextBlock Text="MP4, MKV, MOV or FLV  ·  subfolders included" FontSize="11.5" HorizontalAlignment="Center" Foreground="{StaticResource Faint}" Margin="0,3,0,12"/>
        <StackPanel Orientation="Horizontal" HorizontalAlignment="Center">
          <Button x:Name="BtnAddFiles" Content="Add files" Margin="0,0,8,0"/>
          <Button x:Name="BtnAddFolder" Content="Add folder"/>
        </StackPanel>
      </StackPanel>
    </Grid>

    <!-- settings card -->
    <Border Grid.Row="3" Background="{StaticResource Card}" BorderBrush="{StaticResource Line}" BorderThickness="1" CornerRadius="16" Padding="18,16" Margin="0,0,0,12">
      <StackPanel>
        <DockPanel Margin="2,0,0,0">
          <TextBlock x:Name="QualityLabel" DockPanel.Dock="Right" Foreground="{StaticResource Text}" FontSize="12" FontWeight="SemiBold"/>
          <TextBlock Text="Quality" Foreground="{StaticResource Faint}" FontSize="11.5" FontWeight="Medium"/>
        </DockPanel>
        <Slider x:Name="QualitySlider" Minimum="16" Maximum="30" Value="22" IsSnapToTickEnabled="True" TickFrequency="1" Margin="0,8,0,2"/>
        <DockPanel Margin="2,0,2,0">
          <TextBlock DockPanel.Dock="Right" Text="Smaller files" Foreground="{StaticResource Faint}" FontSize="11"/>
          <TextBlock Text="Higher quality" Foreground="{StaticResource Faint}" FontSize="11"/>
        </DockPanel>

        <StackPanel Margin="0,16,0,0">
          <TextBlock Text="Encoder" Style="{StaticResource Label}"/>
          <StackPanel Orientation="Horizontal">
            <Border Style="{StaticResource Well}" MinHeight="36"><StackPanel x:Name="EngineList" Orientation="Horizontal"/></Border>
            <TextBlock x:Name="EngineInfo" Foreground="{StaticResource Faint}" FontSize="11.5" VerticalAlignment="Center" Margin="12,0,0,0" TextTrimming="CharacterEllipsis"/>
          </StackPanel>
        </StackPanel>
        <WrapPanel Margin="0,14,0,0">
          <StackPanel Margin="0,0,22,12">
            <TextBlock Text="Format" Style="{StaticResource Label}"/>
            <Border Style="{StaticResource Well}">
              <StackPanel Orientation="Horizontal">
                <RadioButton x:Name="RbHevc" GroupName="codec" Style="{StaticResource Seg}" Content="HEVC · Premiere"/>
                <RadioButton x:Name="RbAv1" GroupName="codec" Style="{StaticResource Seg}" Content="AV1 · smallest"/>
              </StackPanel>
            </Border>
          </StackPanel>
          <StackPanel Margin="0,0,22,12">
            <TextBlock Text="Speed" Style="{StaticResource Label}"/>
            <Border Style="{StaticResource Well}">
              <StackPanel Orientation="Horizontal">
                <RadioButton x:Name="RbMax" GroupName="speed" Style="{StaticResource Seg}" Content="Max quality"/>
                <RadioButton x:Name="RbBal" GroupName="speed" Style="{StaticResource Seg}" Content="Balanced"/>
                <RadioButton x:Name="RbFast" GroupName="speed" Style="{StaticResource Seg}" Content="Fast"/>
              </StackPanel>
            </Border>
          </StackPanel>
          <StackPanel Margin="0,0,22,12">
            <TextBlock Text="Bit allocation" Style="{StaticResource Label}"/>
            <Border Style="{StaticResource Well}">
              <StackPanel Orientation="Horizontal">
                <RadioButton x:Name="RbSmart" GroupName="mode" Style="{StaticResource Seg}" Content="Smart" ToolTip="Spends bits where you'd notice them. Smaller files, same look."/>
                <RadioButton x:Name="RbConst" GroupName="mode" Style="{StaticResource Seg}" Content="Constant" ToolTip="Every frame gets exactly the same quality. Bigger files."/>
              </StackPanel>
            </Border>
          </StackPanel>
          <StackPanel Margin="0,0,22,12">
            <TextBlock Text="Videos at once" Style="{StaticResource Label}"/>
            <Border Style="{StaticResource Well}">
              <StackPanel Orientation="Horizontal">
                <RadioButton x:Name="RbJ1" GroupName="jobs" Style="{StaticResource Seg}" Content="1" MinWidth="40"/>
                <RadioButton x:Name="RbJ2" GroupName="jobs" Style="{StaticResource Seg}" Content="2" MinWidth="40"/>
                <RadioButton x:Name="RbJ3" GroupName="jobs" Style="{StaticResource Seg}" Content="3" MinWidth="40"/>
              </StackPanel>
            </Border>
          </StackPanel>
          <StackPanel Margin="0,0,0,12">
            <TextBlock Text="Save to" Style="{StaticResource Label}"/>
            <Border Style="{StaticResource Well}">
              <StackPanel Orientation="Horizontal">
                <RadioButton x:Name="RbOutNext" GroupName="out" Style="{StaticResource Seg}" Content="Compressed folder"/>
                <RadioButton x:Name="RbOutCustom" GroupName="out" Style="{StaticResource Seg}" Content="Choose folder…"/>
              </StackPanel>
            </Border>
            <TextBlock x:Name="OutPathText" Foreground="{StaticResource Faint}" FontSize="11" Margin="2,6,0,0" TextTrimming="CharacterEllipsis" MaxWidth="320" HorizontalAlignment="Left"/>
          </StackPanel>
        </WrapPanel>

        <Border Background="{StaticResource Card2}" CornerRadius="14" Padding="14,10" Margin="0,4,0,0">
          <DockPanel>
            <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
              <Button x:Name="BtnWatchOff" Content="Turn off" Margin="0,0,8,0" Visibility="Collapsed"/>
              <Button x:Name="BtnWatch" Content="Choose folder…" Style="{StaticResource Accent}"/>
            </StackPanel>
            <StackPanel VerticalAlignment="Center">
              <TextBlock Text="Auto-compress folder" FontWeight="SemiBold" FontSize="12.5" Foreground="{StaticResource Text}"/>
              <TextBlock x:Name="WatchText" Foreground="{StaticResource Faint}" FontSize="11.5" Margin="0,2,12,0" TextWrapping="Wrap"/>
            </StackPanel>
          </DockPanel>
        </Border>
      </StackPanel>
    </Border>

    <!-- queue -->
    <Grid Grid.Row="4">
      <ListBox x:Name="Queue" Background="Transparent" BorderThickness="0" Foreground="{StaticResource Text}"
               HorizontalContentAlignment="Stretch" ScrollViewer.HorizontalScrollBarVisibility="Disabled">
        <ListBox.ItemContainerStyle>
          <Style TargetType="ListBoxItem">
            <Setter Property="Margin" Value="0,0,0,6"/>
            <Setter Property="Template">
              <Setter.Value>
                <ControlTemplate TargetType="ListBoxItem"><ContentPresenter/></ControlTemplate>
              </Setter.Value>
            </Setter>
          </Style>
        </ListBox.ItemContainerStyle>
        <ListBox.ItemTemplate>
          <DataTemplate>
            <Border Background="#191918" BorderBrush="#0FFFFFFA" BorderThickness="1" CornerRadius="14" Padding="14,11" ToolTip="Double-click to show in File Explorer">
              <Grid>
                <Grid.ColumnDefinitions>
                  <ColumnDefinition Width="*"/>
                  <ColumnDefinition Width="Auto"/>
                </Grid.ColumnDefinitions>
                <Grid.RowDefinitions>
                  <RowDefinition Height="Auto"/>
                  <RowDefinition Height="Auto"/>
                  <RowDefinition Height="Auto"/>
                </Grid.RowDefinitions>
                <TextBlock Text="{Binding Name}" FontWeight="SemiBold" FontSize="12.5" Foreground="#EDEDEB" TextTrimming="CharacterEllipsis"/>
                <TextBlock Grid.Column="1" Text="{Binding Status}" Foreground="{Binding StatusBrush}" FontWeight="SemiBold" FontSize="12" Margin="12,0,0,0"/>
                <TextBlock Grid.Row="1" Grid.ColumnSpan="2" Text="{Binding Detail}" Foreground="#8A8A85" FontSize="11.5" Margin="0,3,0,8" TextTrimming="CharacterEllipsis"/>
                <ProgressBar Grid.Row="2" Grid.ColumnSpan="2" Height="3" Minimum="0" Maximum="100"
                             Value="{Binding Progress, Mode=OneWay}" Foreground="{Binding StatusBrush}"/>
              </Grid>
            </Border>
          </DataTemplate>
        </ListBox.ItemTemplate>
      </ListBox>
      <TextBlock x:Name="EmptyText" Text="No recordings added yet" HorizontalAlignment="Center" VerticalAlignment="Center" Foreground="#5E5E5A"/>
    </Grid>

    <!-- the dock: a floating capsule for the actions -->
    <Border Grid.Row="5" Margin="0,10,0,0" Height="56" CornerRadius="28" Background="#242428" BorderBrush="#1FFFFFFF" BorderThickness="1" Padding="20,0,8,0">
      <Border.Effect><DropShadowEffect BlurRadius="30" ShadowDepth="10" Direction="270" Opacity="0.45"/></Border.Effect>
      <Grid>
        <Grid.ColumnDefinitions>
          <ColumnDefinition Width="*"/>
          <ColumnDefinition Width="Auto"/>
          <ColumnDefinition Width="Auto"/>
          <ColumnDefinition Width="Auto"/>
        </Grid.ColumnDefinitions>
        <StackPanel VerticalAlignment="Center" Margin="0,0,20,0">
          <TextBlock x:Name="SummaryText" Foreground="{StaticResource Muted}" FontSize="12" TextTrimming="CharacterEllipsis"/>
          <ProgressBar x:Name="OverallBar" Height="3" Minimum="0" Maximum="1" Margin="0,7,0,0" Foreground="White"/>
        </StackPanel>
        <Button x:Name="BtnClear" Grid.Column="1" Content="Clear list" Style="{StaticResource Dock}" Margin="0,0,6,0"/>
        <Button x:Name="BtnTest" Grid.Column="2" Content="Test 20s" Style="{StaticResource Dock}" Margin="0,0,6,0" ToolTip="Compress 20 seconds of the selected video and show a side-by-side comparison"/>
        <Button x:Name="BtnStart" Grid.Column="3" Content="Start compressing" Style="{StaticResource DockAccent}" MinWidth="164"/>
      </Grid>
    </Border>
  </Grid>
</Window>
'@

[RC.Native]::SetAppId('RecordingCompressor.App')
$window = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
$iconPath = Join-Path $PSScriptRoot 'icon.ico'
if ([IO.File]::Exists($iconPath)) {
    try {
        $dec = New-Object System.Windows.Media.Imaging.IconBitmapDecoder((New-Object Uri $iconPath), 'None', 'OnLoad')
        $big = $dec.Frames | Sort-Object { $_.PixelWidth } -Descending | Select-Object -First 1
        $window.Icon = $big
    } catch { }
}
# Ricochet's type: Inter for everything, JetBrains Mono for numbers (both bundled; Segoe UI if they're missing)
$fontDir = Join-Path $PSScriptRoot 'fonts'
if ([IO.File]::Exists((Join-Path $fontDir 'RCInter-Regular.ttf'))) {
    try {
        $fontBase = New-Object Uri ($fontDir.TrimEnd('\') + '\')
        $window.FontFamily = New-Object System.Windows.Media.FontFamily($fontBase, './#RC Inter, Segoe UI Variable Text, Segoe UI')
        $window.Resources['Mono'] = New-Object System.Windows.Media.FontFamily($fontBase, './#RC Mono, Consolas')
    } catch { }
}
$ui = @{}
foreach ($n in 'Banner','BannerText','BtnInstall','DropRect','BtnAddFiles','BtnAddFolder','QualityLabel','QualitySlider',
               'RbHevc','RbAv1','RbOutNext','RbOutCustom','OutPathText','Queue','EmptyText','SummaryText','OverallBar',
               'BtnClear','BtnStart','RbMax','RbBal','RbFast','RbJ1','RbJ2','RbJ3','BtnWatch','BtnWatchOff','WatchText','RbSmart','RbConst','BtnTest','BtnUpdates','VersionText','UpdateBanner','UpdateText','BtnInstallUpdate','LogoImage','EngineList','EngineInfo') {
    $ui[$n] = $window.FindName($n)
}
$window.TaskbarItemInfo = New-Object System.Windows.Shell.TaskbarItemInfo

# ------------------------------------------------------------------ state
# Ricochet's palette: faint grey for waiting, its blue for working, its green and red for done and failed
$C_WAIT = '#8A8A85'; $C_RUN = '#8AB6FF'; $C_DONE = '#45D483'; $C_FAIL = '#FF8080'; $C_SKIP = '#6F6F6A'
$Extensions = @('.mp4', '.mkv', '.mov', '.flv')

$script:items = New-Object 'System.Collections.ObjectModel.ObservableCollection[RC.QueueItem]'
$ui.Queue.ItemsSource = $script:items
$script:running = $false
$script:jobs = New-Object System.Collections.ArrayList
$script:savedBytes = [long]0
$script:installProc = $null
$script:ffmpeg = $null; $script:ffprobe = $null

# ------------------------------------------------------------------ settings
$settingsDir  = Join-Path $env:APPDATA 'RecordingCompressor'
$settingsFile = Join-Path $settingsDir 'settings.json'
$script:cfg = @{ CQ = 22; Codec = 'hevc'; OutDir = ''; Speed = 'balanced'; Jobs = 2; WatchDir = ''; Mode = 'smart'; Engine = ''; HwSig = ''; HwProbes = @{} }
if ([IO.File]::Exists($settingsFile)) {
    try {
        $j = [IO.File]::ReadAllText($settingsFile) | ConvertFrom-Json
        if ($j.CQ) { $script:cfg.CQ = [int]$j.CQ }
        if ($j.Codec) { $script:cfg.Codec = [string]$j.Codec }
        if ($j.Speed) { $script:cfg.Speed = [string]$j.Speed }
        if ($j.Mode) { $script:cfg.Mode = [string]$j.Mode }
        if ($j.Engine) { $script:cfg.Engine = [string]$j.Engine }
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
    $null = $p.StandardError.ReadToEndAsync()
    $out = $p.StandardOutput.ReadToEnd()
    $p.WaitForExit()
    return $out
}

function Probe-File([string]$path) {
    $json = Run-Capture $script:ffprobe ('-v error -probesize 200M -analyzeduration 200M -show_entries format=duration:stream=codec_type -of json ' + (Q $path))
    $o = $json | ConvertFrom-Json
    $audio = @($o.streams | Where-Object { $_.codec_type -eq 'audio' }).Count
    $dur = 0.0
    if ($o.format -and $o.format.duration) {
        $dur = [double]::Parse([string]$o.format.duration, [Globalization.CultureInfo]::InvariantCulture)
    }
    return @{ Audio = $audio; Duration = $dur }
}

function Probe-Item($item) {
    $item.Probed = $true
    try {
        $r = Probe-File $item.Path
        $item.AudioTracks = $r.Audio; $item.Duration = $r.Duration
        $tracks = if ($r.Audio -eq 1) { '1 audio track' } else { "$($r.Audio) audio tracks" }
        $item.BaseDetail = "$(Fmt-Size $item.Size)  ·  $(Fmt-Time $r.Duration)  ·  $tracks"
        $item.Detail = $item.BaseDetail
    } catch {
        Set-State $item 'Failed' "Can't read" $C_FAIL
        $item.Detail = "Not a readable video file  ·  $(Fmt-Size $item.Size)"
    }
}

function Set-State($item, [string]$state, [string]$status, [string]$brush) {
    $item.State = $state; $item.Status = $status; $item.StatusBrush = $brush
}

function Get-OutPath($item) {
    $dir = if ($script:cfg.OutDir) { $script:cfg.OutDir } else { Join-Path ([IO.Path]::GetDirectoryName($item.Path)) 'Compressed' }
    $out = Join-Path $dir ([IO.Path]::GetFileNameWithoutExtension($item.Path) + '.mp4')
    if ($out -eq $item.Path) { $out = Join-Path $dir ([IO.Path]::GetFileNameWithoutExtension($item.Path) + '_compressed.mp4') }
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
                if ($Extensions -contains [IO.Path]::GetExtension($f).ToLower() -and -not $f.EndsWith('.partial.mp4')) { $result.Add($f) }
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
        if ([IO.File]::Exists((Get-OutPath @{ Path = $f }))) { continue }
        if (Test-Busy $f) { $busy++; continue }
        $new.Add($f)
    }
    if ($new.Count -gt 0) { Add-Paths $new.ToArray() }
    $note = if ($busy -gt 0) { "  ·  $busy still recording" } else { '' }
    $ui.WatchText.Text = "Watching $dir (and subfolders)  ·  checked $([DateTime]::Now.ToString('h:mm tt'))$note"
    if ($new.Count -gt 0 -and -not $script:running) { Start-Run }
}

function Update-WatchUi {
    if ($script:cfg.WatchDir) {
        $ui.BtnWatch.Content = 'Change…'
        $ui.BtnWatchOff.Visibility = 'Visible'
        $ui.WatchText.Text = "Watching $($script:cfg.WatchDir) (and subfolders)"
    } else {
        $ui.BtnWatch.Content = 'Choose folder…'
        $ui.BtnWatchOff.Visibility = 'Collapsed'
        $ui.WatchText.Text = 'Pick a folder (like your OBS recordings folder). Everything in it gets compressed, and new recordings are picked up automatically while this app is open.'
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
        if ($f.EndsWith('.partial.mp4')) { continue }
        if ([IO.Path]::GetFileName([IO.Path]::GetDirectoryName($f)) -eq 'Compressed') { continue }
        if ($existing.ContainsKey($f.ToLower())) { continue }
        $existing[$f.ToLower()] = $true
        $item = New-Object RC.QueueItem
        $item.Path = $f
        $item.Name = [IO.Path]::GetFileName($f)
        $item.Size = (New-Object IO.FileInfo $f).Length
        $item.Detail = "$(Fmt-Size $item.Size)  ·  reading…"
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
    Update-Ui
}

function Update-EngineUi {
    $e = $script:eng
    if (-not $e) { return }
    $mainName = if ($e.Main.Codec -eq 'hevc') { "HEVC $($e.Main.Bits)-bit" } else { 'H.264' }
    $av1 = if ($e.Av1.Ok) { "AV1 $($e.Av1.Bits)-bit" } else { 'no AV1' }
    $ui.EngineInfo.Text = "$($e.Label)  ·  $mainName  ·  $av1"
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
function Launch-Job($item, [int]$attempt) {
    $gpu = $attempt -le 2
    $extras = $attempt -eq 0
    $aac = ($attempt -eq 2 -or $attempt -eq 4)
    $out = Get-OutPath $item
    foreach ($j in $script:jobs) { if ($j.Out -eq $out) { $out = $out -replace '\.mp4$', ' (2).mp4' } }
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($out))
    $tmp = $out -replace '\.mp4$', '.partial.mp4'

    $hw    = Get-HwArgs $gpu
    $audio = if ($aac) { '-c:a aac -b:a 320k' } else { '-c:a copy' }
    $maps = ' -map 0:v:0'
    for ($a = 0; $a -lt $item.AudioTracks; $a++) { $maps += " -map 0:a:$a" }
    $arguments = "-hide_banner -nostdin -loglevel error -y -probesize 200M -analyzeduration 200M $hw -i " + (Q $item.Path) +
                 $maps + ' -map_metadata 0 ' + (Get-EncodeArgs $gpu $extras) + " $audio" +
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
        $dir = Join-Path $env:LOCALAPPDATA 'RecordingCompressor\logs'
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
        $item.Detail = $msg + '  ·  double-click for the log'
        $item.Progress = 0
        return
    }

    # Verify before keeping
    try {
        $r = Probe-File $job.Tmp
        $diff = [math]::Abs($r.Duration - $item.Duration)
        if ($r.Audio -ne $item.AudioTracks -or ($item.Duration -gt 0 -and $diff -gt 1.5)) {
            Remove-Temp $job.Tmp
            $why = "Result had $($r.Audio) of $($item.AudioTracks) audio tracks, length off by $([math]::Round($diff,1))s"
            Write-FailLog $job $why $err
            if ($job.Attempt -lt 4) {
                $item.Detail = 'Result didn''t match the original, retrying another way…'
                Launch-Job $item ($job.Attempt + 1)
                return
            }
            Set-State $item 'Failed' 'Check failed' $C_FAIL
            $item.Detail = "$why. Discarded  ·  double-click for the log"
            $item.Progress = 0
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
    $item.Detail = "$(Fmt-Size $item.Size)  →  $(Fmt-Size $outSize)  ·  $($item.AudioTracks) audio tracks kept$aacNote"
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
    $item = $ui.Queue.SelectedItem
    if (-not $item) { $item = $script:items | Where-Object { $_.State -ne 'Failed' } | Select-Object -First 1 }
    if (-not $item) { [System.Windows.MessageBox]::Show('Add a recording first, then click Test.', 'Recording Compressor') | Out-Null; return }
    if (-not $item.Probed) { Probe-Item $item }
    if ($item.Duration -le 0) { return }
    $len = [math]::Min(20, $item.Duration)
    $dir = Join-Path $env:TEMP 'RecordingCompressor'
    [void][IO.Directory]::CreateDirectory($dir)
    $script:test = @{
        Item = $item; Len = $len; Start = [math]::Max(0, $item.Duration / 2 - $len / 2)
        Sample = (Join-Path $dir 'sample.mp4')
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
    $hw = Get-HwArgs $gpu
    $a = "-hide_banner -nostdin -loglevel error -y $hw -ss $(Fmt-Num $t.Start) -i " + (Q $t.Item.Path) +
         " -t $(Fmt-Num $t.Len) -map 0:v:0 " + (Get-EncodeArgs $gpu $gpu) + ' -an ' + (Q $t.Sample)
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
            [System.Windows.MessageBox]::Show("The test encode failed.`n`nFFmpeg: $last", 'Recording Compressor') | Out-Null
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
        [System.Windows.MessageBox]::Show("Couldn't build the comparison video.`n`nFFmpeg: $last", 'Recording Compressor') | Out-Null
        return
    }
    $sampleBytes = (New-Object IO.FileInfo $t.Sample).Length
    $projected = $sampleBytes / $t.Len * $t.Item.Duration
    $pct = [math]::Round(100.0 - ($projected / [math]::Max([double]1, [double]$t.Item.Size) * 100.0))
    $mbps = [math]::Round($sampleBytes * 8 / $t.Len / 1000000)
    Start-Process -FilePath $t.Compare
    [System.Windows.MessageBox]::Show(
        "Playing a split-screen comparison of 20 seconds from the middle of $($t.Item.Name).`n`n" +
        "LEFT half = original      RIGHT half = compressed`n`n" +
        "At these settings the whole video would be about $(Fmt-Size $projected) (about $pct% smaller), video at ~$mbps Mbps.`n`n" +
        "Pause on fast motion and grass to judge it. If it looks good, hit Start compressing.",
        'Test result', 'OK', 'Information') | Out-Null
}

function Update-Ui {
    $count = $script:items.Count
    $ui.EmptyText.Visibility = if ($count -eq 0) { 'Visible' } else { 'Collapsed' }
    $ready = [bool]($script:ffmpeg -and $script:ffprobe)
    $hasPending = @($script:items | Where-Object { $_.State -eq 'Waiting' -or $_.State -eq 'Stopped' }).Count -gt 0
    $ui.BtnClear.IsEnabled = (-not $script:running) -and $count -gt 0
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
    $ui.BtnTest.Content = if ($script:test) { 'Testing…' } else { 'Test 20s' }

    $finished = @($script:items | Where-Object { 'Done','Skipped','Failed' -contains $_.State }).Count
    $frac = 0.0
    foreach ($job in $script:jobs) { if ($job.Item.Duration -gt 0) { $frac += [math]::Min(1, $job.Time / $job.Item.Duration) } }
    $overall = if ($count -gt 0) { ($finished + $frac) / $count } else { 0 }

    if ($script:running) {
        $ui.BtnStart.Content = 'Stop'
        $ui.BtnStart.IsEnabled = $true
        $ui.SummaryText.Text = "Compressing $($script:jobs.Count) at once  ·  $finished of $count done  ·  saved $(Fmt-Size $script:savedBytes)"
        $ui.OverallBar.Value = $overall
        $window.TaskbarItemInfo.ProgressState = 'Normal'
        $window.TaskbarItemInfo.ProgressValue = $overall
    } else {
        $ui.BtnStart.Content = 'Start compressing'
        $hasFailed = @($script:items | Where-Object { $_.State -eq 'Failed' }).Count -gt 0
        $ui.BtnStart.IsEnabled = $ready -and ($hasPending -or $hasFailed) -and -not $script:test
        [long]$total = 0; foreach ($i in $script:items) { $total += $i.Size }
        if (-not $script:hwReady -and $script:ffmpeg) { $ui.SummaryText.Text = 'Checking what your hardware can do…' }
        elseif ($script:test) { $ui.SummaryText.Text = "Testing your settings on 20 seconds of $($script:test.Item.Name)…" }
        elseif ($count -eq 0) { $ui.SummaryText.Text = 'Add some recordings to get started' }
        elseif ($script:savedBytes -gt 0) { $ui.SummaryText.Text = "$count recordings  ·  saved $(Fmt-Size $script:savedBytes)" }
        else { $ui.SummaryText.Text = "$count recordings  ·  $(Fmt-Size $total)" }
        $ui.OverallBar.Value = $overall
        if ($window.TaskbarItemInfo.ProgressState -ne 'Paused') { $window.TaskbarItemInfo.ProgressState = 'None' }
    }
}

function Update-QualityLabel {
    $cq = [int]$ui.QualitySlider.Value
    $desc = if ($cq -le 19) { 'Near-lossless · big files' }
            elseif ($cq -le 23) { 'Visually lossless (recommended)' }
            elseif ($cq -le 26) { 'Great · smaller files' }
            else { 'Good · smallest files' }
    $ui.QualityLabel.Text = "Quality $cq  ·  $desc"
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

$script:ghRepo = 'astro-paanda/recording-compressor'

function Find-GitHubUpdate {
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $req = [Net.HttpWebRequest]::Create("https://api.github.com/repos/$($script:ghRepo)/releases/latest")
        $req.UserAgent = 'RecordingCompressor'; $req.Accept = 'application/vnd.github+json'; $req.Timeout = 6000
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
        $entry = $z.Entries | Where-Object { $_.Name -ieq 'RecordingCompressor.exe' } | Select-Object -First 1
        if (-not $entry) { return $null }
        $exe = Join-Path $dir 'RecordingCompressor.exe'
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
    $stage = Join-Path $env:LOCALAPPDATA 'RecordingCompressor\update'
    $best = $null
    foreach ($f in [IO.Directory]::GetFiles($dl, 'RecordingCompressor*')) {
        $ext = [IO.Path]::GetExtension($f).ToLower()
        $exe = $null
        try {
            if ($ext -eq '.exe') {
                $exe = $f
            } elseif ($ext -eq '.zip') {
                $z = [IO.Compression.ZipFile]::OpenRead($f)
                try {
                    $entry = $z.Entries | Where-Object { $_.Name -ieq 'RecordingCompressor.exe' } | Select-Object -First 1
                    if ($entry) {
                        $dir = Join-Path $stage ([IO.Path]::GetFileNameWithoutExtension($f))
                        [void][IO.Directory]::CreateDirectory($dir)
                        $exe = Join-Path $dir 'RecordingCompressor.exe'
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
            } else { 'Updates only work when the app is opened from RecordingCompressor.exe.' }
            [System.Windows.MessageBox]::Show($msg, 'Recording Compressor') | Out-Null
        }
    }
}

function Install-Update {
    if (-not $script:update) { return }
    if ($script:running -or $script:test) {
        [System.Windows.MessageBox]::Show('Stop or finish the current compressing first, then install the update.', 'Recording Compressor') | Out-Null
        return
    }
    if ($script:update.Source -eq 'GitHub' -and -not $script:update.Exe) {
        try {
            $ui.UpdateText.Text = 'Downloading the update…'
            [System.Windows.Forms.Application]::DoEvents()
            $dir = Join-Path $env:LOCALAPPDATA ('RecordingCompressor\update\' + (Fmt-Ver $script:update.Version))
            [void][IO.Directory]::CreateDirectory($dir)
            $zip = Join-Path $dir 'RecordingCompressor.zip'
            $wc = New-Object Net.WebClient
            $wc.Headers.Add('User-Agent', 'RecordingCompressor')
            $wc.DownloadFile($script:update.Url, $zip)
            $newExe = Get-ExeFromZip $zip $dir
            if (-not $newExe) { throw 'The download did not contain RecordingCompressor.exe' }
            $got = [version]([Diagnostics.FileVersionInfo]::GetVersionInfo($newExe).FileVersion)
            if ($got -le $script:appVersion) { throw "The download is version $(Fmt-Ver $got), not newer" }
            $script:update.Exe = $newExe
        } catch {
            $ui.UpdateText.Text = "Update available: $($script:update.Title)"
            [System.Windows.MessageBox]::Show("Couldn't download the update: $($_.Exception.Message)", 'Recording Compressor') | Out-Null
            return
        }
    }
    $exe = $script:exePath
    if (-not $exe -or -not [IO.File]::Exists($exe)) {
        $exe = Join-Path $env:LOCALAPPDATA 'Programs\RecordingCompressor\RecordingCompressor.exe'
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($exe))
    }
    $old = $exe + '.old'
    try {
        if ([IO.File]::Exists($old)) { [IO.File]::Delete($old) }
        if ([IO.File]::Exists($exe)) { [IO.File]::Move($exe, $old) }
        [IO.File]::Copy($script:update.Exe, $exe, $true)
    } catch {
        try { if (-not [IO.File]::Exists($exe) -and [IO.File]::Exists($old)) { [IO.File]::Move($old, $exe) } } catch { }
        [System.Windows.MessageBox]::Show("Couldn't install the update: $($_.Exception.Message)", 'Recording Compressor') | Out-Null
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
                    $item.Detail = ('{0:N1}x speed  ·  about {1} left  ·  {2}' -f $job.Speed, (Fmt-Time $left), $item.BaseDetail)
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

$window.Add_SourceInitialized({
    $h = (New-Object System.Windows.Interop.WindowInteropHelper $window).Handle
    [RC.Native]::DarkTitleBar($h, 0x00111111)
})
$window.Add_Activated({
    if ($window.TaskbarItemInfo.ProgressState -eq 'Paused') { $window.TaskbarItemInfo.ProgressState = 'None' }
})

$window.Add_DragOver({ param($s, $e)
    if ($e.Data.GetDataPresent([Windows.DataFormats]::FileDrop)) { $e.Effects = 'Copy' } else { $e.Effects = 'None' }
    $e.Handled = $true
})
$window.Add_DragEnter({ $ui.DropRect.Stroke = '#3E86F7'; $ui.DropRect.StrokeThickness = 1.5 })
$window.Add_DragLeave({ $ui.DropRect.Stroke = '#0DFFFFFF'; $ui.DropRect.StrokeThickness = 1 })
$window.Add_Drop({ param($s, $e)
    $ui.DropRect.Stroke = '#0DFFFFFF'; $ui.DropRect.StrokeThickness = 1
    Safe { Add-Paths ([string[]]$e.Data.GetData([Windows.DataFormats]::FileDrop)) }
})

$ui.BtnAddFiles.Add_Click({ Safe {
    $dlg = New-Object Microsoft.Win32.OpenFileDialog
    $dlg.Multiselect = $true
    $dlg.Filter = 'Video recordings|*.mp4;*.mkv;*.mov;*.flv|All files|*.*'
    if ($dlg.ShowDialog($window)) { Add-Paths $dlg.FileNames }
} })
$ui.BtnAddFolder.Add_Click({ Safe {
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = 'Choose a folder of recordings'
    if ($dlg.ShowDialog() -eq 'OK') { Add-Paths @($dlg.SelectedPath) }
} })

$ui.QualitySlider.Value = $script:cfg.CQ
Update-QualityLabel
$ui.QualitySlider.Add_ValueChanged({ $script:cfg.CQ = [int]$ui.QualitySlider.Value; Update-QualityLabel; Save-Settings })

if ($script:cfg.Codec -eq 'av1') { $ui.RbAv1.IsChecked = $true } else { $ui.RbHevc.IsChecked = $true }
$ui.RbHevc.Add_Checked({ $script:cfg.Codec = 'hevc'; Save-Settings })
$ui.RbAv1.Add_Checked({ $script:cfg.Codec = 'av1'; Save-Settings })

switch ($script:cfg.Speed) { 'max' { $ui.RbMax.IsChecked = $true } 'fast' { $ui.RbFast.IsChecked = $true } default { $ui.RbBal.IsChecked = $true } }
$ui.RbMax.Add_Checked({ $script:cfg.Speed = 'max'; Save-Settings })
$ui.RbBal.Add_Checked({ $script:cfg.Speed = 'balanced'; Save-Settings })
$ui.RbFast.Add_Checked({ $script:cfg.Speed = 'fast'; Save-Settings })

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
$ui.RbSmart.Add_Checked({ $script:cfg.Mode = 'smart'; Save-Settings })
$ui.RbConst.Add_Checked({ $script:cfg.Mode = 'constant'; Save-Settings })
$ui.BtnTest.Add_Click({ Safe { Start-Test } })
try { if ($big) { $ui.LogoImage.Source = $big } } catch { }
$ui.VersionText.Text = if ($script:exePath) { "v$(Fmt-Ver $script:appVersion)" } else { 'dev' }
$ui.BtnUpdates.Add_Click({ Safe { Check-Updates $true } })
$ui.BtnInstallUpdate.Add_Click({ Safe { Install-Update } })

$ui.BtnStart.Add_Click({ Safe {
    if ($script:running) { Stop-Run; return }
    # A manual Start also retries anything that failed before
    foreach ($i in $script:items) { if ($i.State -eq 'Failed') { Set-State $i 'Waiting' 'Queued' $C_WAIT; $i.Progress = 0; $i.Detail = $i.BaseDetail; $i.Probed = $false } }
    Update-Ui
    Start-Run
} })
$ui.BtnClear.Add_Click({ Safe { if (-not $script:running) { $script:items.Clear(); $script:savedBytes = 0; Update-Ui } } })

$ui.BtnInstall.Add_Click({ Safe {
    try {
        $script:installProc = Start-Process winget -ArgumentList 'install --id Gyan.FFmpeg -e --accept-source-agreements --accept-package-agreements' -PassThru
        $ui.BtnInstall.IsEnabled = $false
        $ui.BannerText.Text = 'Installing FFmpeg… a window shows the progress. This banner disappears when it finishes.'
    } catch {
        $ui.BannerText.Text = "Couldn't start the installer. Open a terminal and run:  winget install Gyan.FFmpeg   then reopen this app."
    }
} })

$ui.Queue.Add_MouseDoubleClick({ Safe {
    $item = $ui.Queue.SelectedItem
    if (-not $item) { return }
    if ($item.State -eq 'Failed' -and $item.LogPath -and [IO.File]::Exists($item.LogPath)) { Start-Process notepad.exe -ArgumentList (Q $item.LogPath); return }
    $target = $item.Path
    if (($item.State -eq 'Done' -or $item.State -eq 'Skipped') -and $item.OutPath) { $target = $item.OutPath }
    if ([IO.File]::Exists($target)) { Start-Process explorer.exe -ArgumentList ('/select,' + (Q $target)) }
} })

$window.Add_Closing({ param($s, $e)
    if ($script:running) {
        $r = [System.Windows.MessageBox]::Show('A video is still compressing. Stop and close?', 'Recording Compressor', 'YesNo', 'Question')
        if ($r -ne 'Yes') { $e.Cancel = $true; return }
        Stop-Run
    }
    if ($script:test) { try { $script:test.Proc.Kill() } catch { } }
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
