# Shrnk - a small Windows app that shrinks OBS recordings with your GPU.
# Keeps every audio track (copied bit-for-bit), never touches the originals.

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms, System.IO.Compression, System.IO.Compression.FileSystem

function Show-Error($err) {
    $msg = "$err"
    if ($err.InvocationInfo) { $msg += "`n`n" + $err.InvocationInfo.PositionMessage }
    [System.Windows.MessageBox]::Show($msg, 'Shrnk - error', 'OK', 'Error') | Out-Null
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
        private string _sbg = "#1AFFFFFF"; public string StatusBg { get { return _sbg; } set { _sbg = value; Raise("StatusBg"); } }
        private bool _sel; public bool Selected { get { return _sel; } set { _sel = value; Raise("Selected"); } }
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
        Title="Shrnk" Width="496" Height="900" MinWidth="420" MinHeight="640"
        Background="#0F0F11" Foreground="#ECECF0" FontFamily="Segoe UI Variable Text, Segoe UI" FontSize="13"
        AllowDrop="True" WindowStartupLocation="CenterScreen" UseLayoutRounding="True" TextOptions.TextFormattingMode="Ideal">
  <Window.Resources>
    <!-- Ricochet 34: cool zinc greys, hairline edges, 8 px corners, one blue (#4c8dff) for what's picked and the main action -->
    <SolidColorBrush x:Key="BgBrush" Color="#0F0F11"/>
    <SolidColorBrush x:Key="SurfaceBrush" Color="#17171A"/>
    <SolidColorBrush x:Key="HoverBrush" Color="#202024"/>
    <SolidColorBrush x:Key="RaisedBrush" Color="#2A2A2F"/>
    <SolidColorBrush x:Key="SoftBrush" Color="#26262B"/>
    <SolidColorBrush x:Key="EdgeBrush" Color="#0FFFFFFF"/>
    <SolidColorBrush x:Key="Edge2Brush" Color="#1AFFFFFF"/>
    <SolidColorBrush x:Key="TextBrush" Color="#ECECF0"/>
    <SolidColorBrush x:Key="MutedBrush" Color="#A1A1AA"/>
    <SolidColorBrush x:Key="FaintBrush" Color="#8B8B94"/>
    <SolidColorBrush x:Key="AccentBrush" Color="#4C8DFF"/>
    <FontFamily x:Key="Mono">Consolas</FontFamily>
    <FontFamily x:Key="Glyphs">Segoe Fluent Icons, Segoe MDL2 Assets</FontFamily>
    <DropShadowEffect x:Key="Lift" BlurRadius="10" ShadowDepth="2" Direction="270" Opacity="0.35"/>

    <Style TargetType="TextBlock"><Setter Property="TextOptions.TextRenderingMode" Value="ClearType"/></Style>

    <!-- chip: the everyday button, a surface with a hairline edge -->
    <Style TargetType="Button">
      <Setter Property="Foreground" Value="{StaticResource TextBrush}"/>
      <Setter Property="Background" Value="{StaticResource SurfaceBrush}"/>
      <Setter Property="BorderBrush" Value="{StaticResource Edge2Brush}"/>
      <Setter Property="Padding" Value="12,0"/>
      <Setter Property="Height" Value="32"/>
      <Setter Property="FontSize" Value="12.5"/>
      <Setter Property="FontWeight" Value="Medium"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="b" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="8" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="{StaticResource HoverBrush}"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="b" Property="Background" Value="{StaticResource RaisedBrush}"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.4"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <!-- primary: the one blue action -->
    <Style x:Key="Primary" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Foreground" Value="White"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="b" Background="#4C8DFF" CornerRadius="8" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="#5E99FF"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="b" Property="Background" Value="#3F80F2"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.4"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <!-- soft: the dock's Tools-like button, and message actions -->
    <Style x:Key="Soft" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Background" Value="{StaticResource SoftBrush}"/>
      <Setter Property="BorderBrush" Value="Transparent"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
    </Style>
    <Style x:Key="MsgAction" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Background" Value="#3A3A3F"/>
      <Setter Property="BorderBrush" Value="Transparent"/>
      <Setter Property="Height" Value="28"/>
      <Setter Property="Padding" Value="10,0"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
    </Style>
    <Style x:Key="Ghost" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="BorderBrush" Value="Transparent"/>
      <Setter Property="Foreground" Value="{StaticResource MutedBrush}"/>
    </Style>

    <!-- segmented choice: a surface well; the picked one is a raised grey block -->
    <Style x:Key="SegWell" TargetType="Border">
      <Setter Property="Background" Value="{StaticResource SurfaceBrush}"/>
      <Setter Property="BorderBrush" Value="{StaticResource EdgeBrush}"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="CornerRadius" Value="8"/>
      <Setter Property="Padding" Value="2"/>
      <Setter Property="HorizontalAlignment" Value="Left"/>
      <Setter Property="VerticalAlignment" Value="Center"/>
    </Style>
    <Style x:Key="Seg" TargetType="RadioButton">
      <Setter Property="Foreground" Value="{StaticResource FaintBrush}"/>
      <Setter Property="FontSize" Value="12"/>
      <Setter Property="FontWeight" Value="Medium"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RadioButton">
            <Border x:Name="b" Background="Transparent" CornerRadius="6" Padding="10,0" Height="30" MinWidth="34">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter Property="Foreground" Value="{StaticResource TextBrush}"/></Trigger>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="b" Property="Background" Value="{StaticResource RaisedBrush}"/>
                <Setter TargetName="b" Property="Effect"><Setter.Value><DropShadowEffect BlurRadius="3" ShadowDepth="1" Direction="270" Opacity="0.45"/></Setter.Value></Setter>
                <Setter Property="Foreground" Value="White"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.4"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- a small square icon button (row actions) -->
    <Style x:Key="IconBtn" TargetType="Button">
      <Setter Property="Foreground" Value="{StaticResource MutedBrush}"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Width" Value="28"/>
      <Setter Property="Height" Value="28"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="b" Background="Transparent" CornerRadius="6">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="b" Property="Background" Value="{StaticResource SoftBrush}"/>
                <Setter Property="Foreground" Value="{StaticResource TextBrush}"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.35"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- preset tile: Ricochet's tile; the picked one gets the blue ring -->
    <Style x:Key="Tile" TargetType="RadioButton">
      <Setter Property="Foreground" Value="{StaticResource MutedBrush}"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RadioButton">
            <Border x:Name="b" Background="{StaticResource SurfaceBrush}" BorderBrush="{StaticResource EdgeBrush}" BorderThickness="1" CornerRadius="8" Padding="12,0" Height="64">
              <ContentPresenter VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="#1C1C20"/></Trigger>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="b" Property="Background" Value="{StaticResource HoverBrush}"/>
                <Setter TargetName="b" Property="BorderBrush" Value="{StaticResource AccentBrush}"/>
                <Setter Property="Foreground" Value="White"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.45"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- grouped rows: a surface card with hairline separators -->
    <Style x:Key="Group" TargetType="Border">
      <Setter Property="Background" Value="{StaticResource SurfaceBrush}"/>
      <Setter Property="BorderBrush" Value="{StaticResource EdgeBrush}"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="CornerRadius" Value="12"/>
    </Style>
    <!-- a row inside a group: 44 tall, a hairline above every row but the first -->
    <Style x:Key="Row" TargetType="Border">
      <Setter Property="BorderBrush" Value="{StaticResource EdgeBrush}"/>
      <Setter Property="BorderThickness" Value="0,1,0,0"/>
      <Setter Property="Padding" Value="0,6"/>
      <Setter Property="MinHeight" Value="44"/>
    </Style>
    <Style x:Key="SecHead" TargetType="TextBlock">
      <Setter Property="FontSize" Value="13"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Foreground" Value="{StaticResource TextBrush}"/>
      <Setter Property="VerticalAlignment" Value="Center"/>
    </Style>
    <!-- the grey link at the right of a section title -->
    <Style x:Key="Link" TargetType="Button">
      <Setter Property="Foreground" Value="{StaticResource FaintBrush}"/>
      <Setter Property="FontSize" Value="12"/>
      <Setter Property="FontWeight" Value="Medium"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <ContentPresenter VerticalAlignment="Center"/>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter Property="Foreground" Value="{StaticResource TextBrush}"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.4"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="RowLabel" TargetType="TextBlock">
      <Setter Property="Foreground" Value="{StaticResource FaintBrush}"/>
      <Setter Property="FontSize" Value="13"/>
      <Setter Property="FontWeight" Value="Medium"/>
      <Setter Property="VerticalAlignment" Value="Center"/>
    </Style>

    <Style TargetType="ProgressBar">
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ProgressBar">
            <Grid>
              <Border CornerRadius="1" Background="#14FFFFFF"/>
              <Border x:Name="PART_Track"/>
              <Border x:Name="PART_Indicator" CornerRadius="1" Background="{TemplateBinding Foreground}" HorizontalAlignment="Left"/>
            </Grid>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- slider: grey rail, light fill, white square knob -->
    <Style TargetType="Slider">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Slider">
            <Grid Height="24">
              <Border Height="4" CornerRadius="2" Background="#2A2A2F" VerticalAlignment="Center"/>
              <Track x:Name="PART_Track">
                <Track.DecreaseRepeatButton>
                  <RepeatButton Command="Slider.DecreaseLarge" Focusable="False">
                    <RepeatButton.Template>
                      <ControlTemplate TargetType="RepeatButton">
                        <Border Background="Transparent"><Border Height="4" CornerRadius="2" Background="#A1A1AA" VerticalAlignment="Center"/></Border>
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
                  <Thumb Width="14" Height="14">
                    <Thumb.Template>
                      <ControlTemplate TargetType="Thumb">
                        <Border Background="White" CornerRadius="4"><Border.Effect><DropShadowEffect BlurRadius="4" ShadowDepth="1" Direction="270" Opacity="0.45"/></Border.Effect></Border>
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
                    <ControlTemplate TargetType="Thumb"><Border CornerRadius="3" Background="#2E2E34"/></ControlTemplate>
                  </Thumb.Template>
                </Thumb>
              </Track.Thumb>
            </Track>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
  </Window.Resources>

  <Grid>
    <Grid.RowDefinitions>
      <RowDefinition Height="56"/>
      <RowDefinition Height="*"/>
    </Grid.RowDefinitions>

    <!-- header: name, the encoder in use underneath, updates on the right -->
    <DockPanel Grid.Row="0" Margin="16,0,12,0">
      <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
        <TextBlock x:Name="VersionText" Foreground="{StaticResource FaintBrush}" FontSize="11.5" FontFamily="{DynamicResource Mono}" VerticalAlignment="Center" Margin="0,0,8,0"/>
        <Button x:Name="BtnUpdates" Style="{StaticResource Ghost}" Width="32" Height="32" Padding="0" ToolTip="Check for updates">
          <TextBlock Text="&#xE895;" FontFamily="{StaticResource Glyphs}" FontSize="14"/>
        </Button>
      </StackPanel>
      <StackPanel VerticalAlignment="Center">
        <TextBlock Text="Shrnk" FontSize="15" FontWeight="SemiBold" Foreground="{StaticResource TextBrush}" TextTrimming="CharacterEllipsis"/>
        <TextBlock x:Name="HeaderSub" Text="Every audio track kept · originals never touched" FontSize="12" Foreground="{StaticResource FaintBrush}" Margin="0,2,0,0" TextTrimming="CharacterEllipsis"/>
      </StackPanel>
    </DockPanel>

    <ScrollViewer x:Name="Scroller" Grid.Row="1" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
      <StackPanel Margin="16,8,16,96">

        <!-- messages -->
        <Border x:Name="UpdateBanner" Background="#232327" BorderBrush="{StaticResource Edge2Brush}" BorderThickness="1" CornerRadius="10" Padding="14,6,6,6" Margin="0,0,0,16" Visibility="Collapsed">
          <DockPanel>
            <Button x:Name="BtnInstallUpdate" DockPanel.Dock="Right" Content="Install &amp; restart" Style="{StaticResource MsgAction}" Margin="10,0,0,0"/>
            <Border Width="6" Height="6" CornerRadius="2" Background="{StaticResource AccentBrush}" VerticalAlignment="Center" Margin="0,0,10,0"/>
            <TextBlock x:Name="UpdateText" VerticalAlignment="Center" TextWrapping="Wrap" FontSize="12.5" Foreground="{StaticResource TextBrush}"/>
          </DockPanel>
        </Border>
        <Border x:Name="Banner" Background="#2A1D1F" BorderBrush="#4DFF5A5F" BorderThickness="1" CornerRadius="10" Padding="14,6,6,6" Margin="0,0,0,16" Visibility="Collapsed">
          <DockPanel>
            <Button x:Name="BtnInstall" DockPanel.Dock="Right" Content="Install FFmpeg" Style="{StaticResource MsgAction}" Margin="10,0,0,0"/>
            <Border Width="6" Height="6" CornerRadius="2" Background="#FF5A5F" VerticalAlignment="Center" Margin="0,0,10,0"/>
            <TextBlock x:Name="BannerText" VerticalAlignment="Center" TextWrapping="Wrap" FontSize="12.5" Foreground="{StaticResource TextBrush}"
                       Text="FFmpeg isn't installed yet. It's free and does the compressing."/>
          </DockPanel>
        </Border>

        <!-- preset: three tiles, like Ricochet's -->
        <DockPanel Margin="0,4,0,12">
          <Button x:Name="BtnCustomize" DockPanel.Dock="Right" Content="Customize" Style="{StaticResource Link}"/>
          <TextBlock Text="Preset" Style="{StaticResource SecHead}"/>
        </DockPanel>
        <UniformGrid Columns="3">
          <RadioButton x:Name="RbPBest" GroupName="preset" Style="{StaticResource Tile}" Margin="0,0,4,0" ToolTip="Quality 18 · slowest, most careful encoding · every frame the same quality">
            <StackPanel>
              <TextBlock Text="Best quality" FontSize="13" FontWeight="SemiBold"/>
              <TextBlock Text="Biggest files" FontSize="11.5" Foreground="{StaticResource FaintBrush}" Margin="0,3,0,0"/>
            </StackPanel>
          </RadioButton>
          <RadioButton x:Name="RbPBal" GroupName="preset" Style="{StaticResource Tile}" Margin="4,0" ToolTip="Quality 21 · balanced speed · smart bit allocation. Hard to tell from the original.">
            <StackPanel>
              <TextBlock Text="Balanced" FontSize="13" FontWeight="SemiBold"/>
              <TextBlock Text="Recommended" FontSize="11.5" Foreground="{StaticResource FaintBrush}" Margin="0,3,0,0"/>
            </StackPanel>
          </RadioButton>
          <RadioButton x:Name="RbPSmall" GroupName="preset" Style="{StaticResource Tile}" Margin="4,0,0,0" ToolTip="Quality 25 · balanced speed · smart bit allocation. Noticeably smaller files.">
            <StackPanel>
              <TextBlock Text="Smallest" FontSize="13" FontWeight="SemiBold"/>
              <TextBlock Text="Still looks good" FontSize="11.5" Foreground="{StaticResource FaintBrush}" Margin="0,3,0,0"/>
            </StackPanel>
          </RadioButton>
        </UniformGrid>
        <TextBlock x:Name="PresetNote" FontSize="12" Foreground="{StaticResource FaintBrush}" Margin="2,10,0,0" TextTrimming="CharacterEllipsis"/>

        <!-- everything else, folded away until Customize -->
        <Border x:Name="AdvPanel" Style="{StaticResource Group}" Padding="14,4" Margin="0,12,0,0" Visibility="Collapsed">
          <StackPanel>
            <Border Style="{StaticResource Row}" BorderThickness="0">
              <Grid>
                <Grid.ColumnDefinitions><ColumnDefinition Width="100"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                <StackPanel VerticalAlignment="Center">
                  <TextBlock Text="Quality" Style="{StaticResource RowLabel}"/>
                  <TextBlock x:Name="QualityLabel" Foreground="#6E6E76" FontSize="11" Margin="0,1,0,0"/>
                </StackPanel>
                <Slider x:Name="QualitySlider" Grid.Column="1" Minimum="16" Maximum="30" Value="22" IsSnapToTickEnabled="True" TickFrequency="1" VerticalAlignment="Center" Margin="0,0,12,0"
                        ToolTip="Left: higher quality, bigger files. Right: smaller files."/>
                <Border Grid.Column="2" Width="46" Height="30" CornerRadius="6" Background="#111113" BorderBrush="{StaticResource Edge2Brush}" BorderThickness="1" VerticalAlignment="Center">
                  <TextBlock x:Name="QualityValue" FontFamily="{DynamicResource Mono}" FontSize="13" Foreground="{StaticResource TextBrush}" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,9,0"/>
                </Border>
              </Grid>
            </Border>
            <Border Style="{StaticResource Row}">
              <Grid>
                <Grid.ColumnDefinitions><ColumnDefinition Width="100"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                <TextBlock Text="Speed" Style="{StaticResource RowLabel}"/>
                <Border Grid.Column="1" Style="{StaticResource SegWell}">
                  <StackPanel Orientation="Horizontal">
                    <RadioButton x:Name="RbMax" GroupName="speed" Style="{StaticResource Seg}" Content="Max quality"/>
                    <RadioButton x:Name="RbBal" GroupName="speed" Style="{StaticResource Seg}" Content="Balanced"/>
                    <RadioButton x:Name="RbFast" GroupName="speed" Style="{StaticResource Seg}" Content="Fast"/>
                  </StackPanel>
                </Border>
              </Grid>
            </Border>
            <Border Style="{StaticResource Row}">
              <Grid>
                <Grid.ColumnDefinitions><ColumnDefinition Width="100"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                <TextBlock Text="Bits" Style="{StaticResource RowLabel}" ToolTip="How bits are spread across the video"/>
                <Border Grid.Column="1" Style="{StaticResource SegWell}">
                  <StackPanel Orientation="Horizontal">
                    <RadioButton x:Name="RbSmart" GroupName="mode" Style="{StaticResource Seg}" Content="Smart" ToolTip="Spends bits where you'd notice them. Smaller files, same look."/>
                    <RadioButton x:Name="RbConst" GroupName="mode" Style="{StaticResource Seg}" Content="Constant" ToolTip="Every frame gets exactly the same quality. Bigger files."/>
                  </StackPanel>
                </Border>
              </Grid>
            </Border>
            <Border Style="{StaticResource Row}">
              <Grid>
                <Grid.ColumnDefinitions><ColumnDefinition Width="100"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                <TextBlock Text="Format" Style="{StaticResource RowLabel}"/>
                <Border Grid.Column="1" Style="{StaticResource SegWell}">
                  <StackPanel Orientation="Horizontal">
                    <RadioButton x:Name="RbHevc" GroupName="codec" Style="{StaticResource Seg}" Content="HEVC · Premiere"/>
                    <RadioButton x:Name="RbAv1" GroupName="codec" Style="{StaticResource Seg}" Content="AV1 · smallest"/>
                  </StackPanel>
                </Border>
              </Grid>
            </Border>
            <Border Style="{StaticResource Row}">
              <Grid>
                <Grid.ColumnDefinitions><ColumnDefinition Width="100"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                <TextBlock Text="Encoder" Style="{StaticResource RowLabel}"/>
                <StackPanel Grid.Column="1" VerticalAlignment="Center">
                  <Border Style="{StaticResource SegWell}" MinHeight="36"><StackPanel x:Name="EngineList" Orientation="Horizontal"/></Border>
                  <TextBlock x:Name="EngineInfo" Foreground="{StaticResource FaintBrush}" FontSize="12" Margin="2,6,0,2" TextTrimming="CharacterEllipsis"/>
                </StackPanel>
              </Grid>
            </Border>
            <Border Style="{StaticResource Row}">
              <Grid>
                <Grid.ColumnDefinitions><ColumnDefinition Width="100"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                <TextBlock Text="At once" Style="{StaticResource RowLabel}" ToolTip="How many videos compress at the same time"/>
                <Border Grid.Column="1" Style="{StaticResource SegWell}">
                  <StackPanel Orientation="Horizontal">
                    <RadioButton x:Name="RbJ1" GroupName="jobs" Style="{StaticResource Seg}" Content="1 video"/>
                    <RadioButton x:Name="RbJ2" GroupName="jobs" Style="{StaticResource Seg}" Content="2"/>
                    <RadioButton x:Name="RbJ3" GroupName="jobs" Style="{StaticResource Seg}" Content="3"/>
                  </StackPanel>
                </Border>
              </Grid>
            </Border>
            <Border Style="{StaticResource Row}">
              <Grid>
                <Grid.ColumnDefinitions><ColumnDefinition Width="100"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                <TextBlock Text="Save to" Style="{StaticResource RowLabel}"/>
                <StackPanel Grid.Column="1" VerticalAlignment="Center">
                  <Border Style="{StaticResource SegWell}">
                    <StackPanel Orientation="Horizontal">
                      <RadioButton x:Name="RbOutNext" GroupName="out" Style="{StaticResource Seg}" Content="Compressed folder"/>
                      <RadioButton x:Name="RbOutCustom" GroupName="out" Style="{StaticResource Seg}" Content="Choose…"/>
                    </StackPanel>
                  </Border>
                  <TextBlock x:Name="OutPathText" Foreground="{StaticResource FaintBrush}" FontSize="12" Margin="2,6,0,2" TextTrimming="CharacterEllipsis"/>
                </StackPanel>
              </Grid>
            </Border>
            <Border Style="{StaticResource Row}" Padding="0,8">
              <Grid>
                <Grid.ColumnDefinitions><ColumnDefinition Width="100"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                <TextBlock Text="Watch" Style="{StaticResource RowLabel}" ToolTip="Auto-compress a folder"/>
                <TextBlock x:Name="WatchText" Grid.Column="1" Foreground="{StaticResource FaintBrush}" FontSize="12" VerticalAlignment="Center" TextWrapping="Wrap" Margin="0,0,10,0"/>
                <StackPanel Grid.Column="2" Orientation="Horizontal" VerticalAlignment="Center">
                  <Button x:Name="BtnWatchOff" Content="Off" Style="{StaticResource Ghost}" Margin="0,0,4,0" Visibility="Collapsed"/>
                  <Button x:Name="BtnWatch" Content="Choose…"/>
                </StackPanel>
              </Grid>
            </Border>
          </StackPanel>
        </Border>

        <!-- recordings: the main thing; an empty state until there's something in it -->
        <DockPanel Margin="0,28,0,12">
          <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
            <Button x:Name="BtnAddMore" Content="Add" Style="{StaticResource Link}" Margin="0,0,16,0" ToolTip="Add recordings (Ctrl+O)"/>
            <Button x:Name="BtnClear" Content="Clear" Style="{StaticResource Link}"/>
          </StackPanel>
          <TextBlock x:Name="RecTitle" Text="Recordings" Style="{StaticResource SecHead}"/>
        </DockPanel>
        <Grid>
          <Border x:Name="EmptyText" Style="{StaticResource Group}" Height="220">
            <StackPanel VerticalAlignment="Center" HorizontalAlignment="Center">
              <Border Width="40" Height="40" CornerRadius="10" Background="{StaticResource SoftBrush}" HorizontalAlignment="Center">
                <TextBlock Text="&#xE898;" FontFamily="{StaticResource Glyphs}" FontSize="16" Foreground="{StaticResource MutedBrush}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
              </Border>
              <TextBlock Text="Drop recordings here" FontSize="14" FontWeight="SemiBold" HorizontalAlignment="Center" Foreground="{StaticResource TextBrush}" Margin="0,12,0,0"/>
              <TextBlock Text="Files or whole folders · MP4, MKV, MOV, FLV" FontSize="13" HorizontalAlignment="Center" Foreground="{StaticResource FaintBrush}" Margin="0,4,0,14"/>
              <StackPanel Orientation="Horizontal" HorizontalAlignment="Center">
                <Button x:Name="BtnAddFiles" Style="{StaticResource Primary}" Margin="0,0,8,0" Padding="14,0">
                  <StackPanel Orientation="Horizontal">
                    <TextBlock Text="&#xE710;" FontFamily="{StaticResource Glyphs}" FontSize="11" VerticalAlignment="Center" Margin="0,0,7,0"/>
                    <TextBlock Text="Add files" VerticalAlignment="Center"/>
                  </StackPanel>
                </Button>
                <Button x:Name="BtnAddFolder" Content="Add folder"/>
              </StackPanel>
            </StackPanel>
          </Border>
          <ItemsControl x:Name="Queue" Foreground="{StaticResource TextBrush}" Margin="-10,0">
            <ItemsControl.ItemTemplate>
              <DataTemplate>
                <Border x:Name="row" CornerRadius="8" Padding="10,9,8,9" Cursor="Hand" Background="Transparent">
                  <Grid>
                    <Grid.ColumnDefinitions>
                      <ColumnDefinition Width="*"/>
                      <ColumnDefinition Width="Auto"/>
                      <ColumnDefinition Width="Auto"/>
                    </Grid.ColumnDefinitions>
                    <Grid.RowDefinitions>
                      <RowDefinition Height="Auto"/>
                      <RowDefinition Height="Auto"/>
                    </Grid.RowDefinitions>
                    <StackPanel VerticalAlignment="Center" Margin="0,0,10,0">
                      <TextBlock Text="{Binding Name}" FontWeight="Medium" FontSize="13" Foreground="#ECECF0" TextTrimming="CharacterEllipsis"/>
                      <TextBlock Text="{Binding Detail}" Foreground="#8B8B94" FontSize="12" Margin="0,3,0,0" TextTrimming="CharacterEllipsis"/>
                    </StackPanel>
                    <!-- shows on hover: show in folder, remove -->
                    <StackPanel x:Name="acts" Grid.Column="1" Orientation="Horizontal" VerticalAlignment="Center" Opacity="0" Margin="0,0,6,0">
                      <Button Tag="show" Style="{StaticResource IconBtn}" ToolTip="Show in File Explorer">
                        <TextBlock Text="&#xE838;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="12"/>
                      </Button>
                      <Button Tag="remove" Style="{StaticResource IconBtn}" ToolTip="Remove from the list (Delete)">
                        <TextBlock Text="&#xE711;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="11"/>
                      </Button>
                    </StackPanel>
                    <Border Grid.Column="2" CornerRadius="6" Padding="8,3" Background="{Binding StatusBg}" VerticalAlignment="Center">
                      <TextBlock Text="{Binding Status}" Foreground="{Binding StatusBrush}" FontWeight="SemiBold" FontSize="11.5"/>
                    </Border>
                    <ProgressBar x:Name="bar" Grid.Row="1" Grid.ColumnSpan="3" Height="2" Minimum="0" Maximum="100" Margin="0,9,0,0" Visibility="Collapsed"
                                 Value="{Binding Progress, Mode=OneWay}" Foreground="{Binding StatusBrush}"/>
                  </Grid>
                </Border>
                <DataTemplate.Triggers>
                  <Trigger SourceName="row" Property="IsMouseOver" Value="True">
                    <Setter TargetName="row" Property="Background" Value="#0AFFFFFF"/>
                    <Setter TargetName="acts" Property="Opacity" Value="1"/>
                  </Trigger>
                  <DataTrigger Binding="{Binding Selected}" Value="True"><Setter TargetName="row" Property="Background" Value="#17171A"/></DataTrigger>
                  <DataTrigger Binding="{Binding StatusBrush}" Value="#4C8DFF"><Setter TargetName="bar" Property="Visibility" Value="Visible"/></DataTrigger>
                </DataTemplate.Triggers>
              </DataTemplate>
            </ItemsControl.ItemTemplate>
          </ItemsControl>
          <!-- lights up blue while something is dragged over the window -->
          <Rectangle x:Name="DropRect" RadiusX="12" RadiusY="12" Stroke="#00FFFFFF" StrokeThickness="1.5" IsHitTestVisible="False" Margin="-6"/>
        </Grid>
      </StackPanel>
    </ScrollViewer>

    <Rectangle Grid.Row="1" Height="84" VerticalAlignment="Bottom" IsHitTestVisible="False">
      <Rectangle.Fill>
        <LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
          <GradientStop Color="#000F0F11" Offset="0"/>
          <GradientStop Color="#F20F0F11" Offset="0.7"/>
        </LinearGradientBrush>
      </Rectangle.Fill>
    </Rectangle>

    <Border Grid.Row="1" VerticalAlignment="Bottom" Margin="16,0,16,16" Height="52" Style="{StaticResource Group}" Padding="8,0">
      <Border.Effect><DropShadowEffect BlurRadius="24" ShadowDepth="8" Direction="270" Opacity="0.45"/></Border.Effect>
      <Grid>
        <Grid.ColumnDefinitions>
          <ColumnDefinition Width="Auto"/>
          <ColumnDefinition Width="*"/>
          <ColumnDefinition Width="Auto"/>
        </Grid.ColumnDefinitions>
        <Button x:Name="BtnTest" Height="36" Padding="12,0" Background="#2A2A2F" BorderBrush="Transparent" FontWeight="SemiBold" VerticalAlignment="Center"
                ToolTip="Compress 20 seconds of the picked recording with your settings and play it side by side with the original">
          <StackPanel Orientation="Horizontal">
            <TextBlock Text="&#xE768;" FontFamily="{StaticResource Glyphs}" FontSize="12" VerticalAlignment="Center" Margin="0,0,8,0"/>
            <TextBlock x:Name="BtnTestText" Text="Preview" VerticalAlignment="Center"/>
          </StackPanel>
        </Button>
        <StackPanel Grid.Column="1" VerticalAlignment="Center" Margin="12,0,10,0">
          <TextBlock x:Name="SummaryText" Foreground="{StaticResource MutedBrush}" FontSize="12" TextTrimming="CharacterEllipsis"/>
          <ProgressBar x:Name="OverallBar" Height="2" Minimum="0" Maximum="1" Margin="0,5,0,0" Foreground="#4C8DFF"/>
        </StackPanel>
        <Button x:Name="BtnStart" Grid.Column="2" Content="Compress" Style="{StaticResource Primary}" Height="36" MinWidth="104" Padding="16,0" VerticalAlignment="Center" ToolTip="Start compressing (Ctrl+Enter)"/>
      </Grid>
    </Border>
  </Grid>
</Window>
'@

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
               'BtnClear','BtnStart','RbMax','RbBal','RbFast','RbJ1','RbJ2','RbJ3','BtnWatch','BtnWatchOff','WatchText','RbSmart','RbConst','BtnTest','BtnUpdates','VersionText','UpdateBanner','UpdateText','BtnInstallUpdate','EngineList','EngineInfo','QualityValue','BtnTestText','HeaderSub','Scroller','RbPBest','RbPBal','RbPSmall','BtnCustomize','AdvPanel','BtnAddMore','PresetNote','RecTitle') {
    $ui[$n] = $window.FindName($n)
}
$window.TaskbarItemInfo = New-Object System.Windows.Shell.TaskbarItemInfo

# ------------------------------------------------------------------ state
# Ricochet 34's palette: faint grey for waiting, its blue for working, its green and red for done and failed
$C_WAIT = '#8B8B94'; $C_RUN = '#4C8DFF'; $C_DONE = '#3DDC84'; $C_FAIL = '#FF5A5F'; $C_SKIP = '#55555C'
$Extensions = @('.mp4', '.mkv', '.mov', '.flv')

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
    # the pill behind the status: the same colour, faint
    $item.StatusBg = switch ($brush) { $C_RUN { '#264C8DFF' } $C_DONE { '#223DDC84' } $C_FAIL { '#26FF5A5F' } default { '#14FFFFFF' } }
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
    $ui.WatchText.Text = "Auto-compressing $([IO.Path]::GetFileName($dir.TrimEnd('\'))) · checked $([DateTime]::Now.ToString('h:mm tt'))$note"
    if ($new.Count -gt 0 -and -not $script:running) { Start-Run }
}

function Update-WatchUi {
    if ($script:cfg.WatchDir) {
        $ui.BtnWatch.Content = 'Change…'
        $ui.BtnWatchOff.Visibility = 'Visible'
        $ui.WatchText.Text = "Auto-compressing $([IO.Path]::GetFileName($script:cfg.WatchDir.TrimEnd('\'))) and its subfolders"
    } else {
        $ui.BtnWatch.Content = 'Choose…'
        $ui.BtnWatchOff.Visibility = 'Collapsed'
        $ui.WatchText.Text = 'Off · auto-compress a folder as recordings land'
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
    Sync-Preset
    Update-Ui
}

function Update-EngineUi {
    $e = $script:eng
    if (-not $e) { return }
    $mainName = if ($e.Main.Codec -eq 'hevc') { "HEVC $($e.Main.Bits)-bit" } else { 'H.264' }
    $av1 = if ($e.Av1.Ok) { "AV1 $($e.Av1.Bits)-bit" } else { 'no AV1' }
    $ui.EngineInfo.Text = "$($e.Label)  ·  $mainName  ·  $av1"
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
    $item = if ($script:selected -and $script:items.Contains($script:selected)) { $script:selected } else { $null }
    if (-not $item) { $item = $script:items | Where-Object { $_.State -ne 'Failed' } | Select-Object -First 1 }
    if (-not $item) { [System.Windows.MessageBox]::Show('Add a recording first, then click Test.', 'Shrnk') | Out-Null; return }
    if (-not $item.Probed) { Probe-Item $item }
    if ($item.Duration -le 0) { return }
    $len = [math]::Min(20, $item.Duration)
    $dir = Join-Path $env:TEMP 'Shrnk'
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
            [System.Windows.MessageBox]::Show("The test encode failed.`n`nFFmpeg: $last", 'Shrnk') | Out-Null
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
        [System.Windows.MessageBox]::Show("Couldn't build the comparison video.`n`nFFmpeg: $last", 'Shrnk') | Out-Null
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
            [System.Windows.MessageBox]::Show($msg, 'Shrnk') | Out-Null
        }
    }
}

function Install-Update {
    if (-not $script:update) { return }
    if ($script:running -or $script:test) {
        [System.Windows.MessageBox]::Show('Stop or finish the current compressing first, then install the update.', 'Shrnk') | Out-Null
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
            [System.Windows.MessageBox]::Show("Couldn't download the update: $($_.Exception.Message)", 'Shrnk') | Out-Null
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
        [System.Windows.MessageBox]::Show("Couldn't install the update: $($_.Exception.Message)", 'Shrnk') | Out-Null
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
    [RC.Native]::DarkTitleBar($h, 0x00110F0F)
})
$window.Add_Activated({
    if ($window.TaskbarItemInfo.ProgressState -eq 'Paused') { $window.TaskbarItemInfo.ProgressState = 'None' }
})

$window.Add_DragOver({ param($s, $e)
    if ($e.Data.GetDataPresent([Windows.DataFormats]::FileDrop)) { $e.Effects = 'Copy' } else { $e.Effects = 'None' }
    $e.Handled = $true
})
$window.Add_DragEnter({ $ui.DropRect.Stroke = '#4C8DFF' })
$window.Add_DragLeave({ $ui.DropRect.Stroke = '#00FFFFFF' })
$window.Add_Drop({ param($s, $e)
    $ui.DropRect.Stroke = '#00FFFFFF'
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
        $r = [System.Windows.MessageBox]::Show('A video is still compressing. Stop and close?', 'Shrnk', 'YesNo', 'Question')
        if ($r -ne 'Yes') { $e.Cancel = $true; return }
        Stop-Run
    }
    if ($script:test) { try { $script:test.Proc.Kill() } catch { } }
    if ($window.WindowState -eq 'Normal') { $script:cfg.Win = @{ L = $window.Left; T = $window.Top; W = $window.Width; H = $window.Height } }
    Save-Settings
})

# ------------------------------------------------------------------ design preview
# A file named demo.txt containing "on" next to Shrnk.exe fills the list with sample rows in every state,
# so the design can be checked without compressing anything. Nothing is read or written.
try {
    $demo = if ($script:exePath) { Join-Path ([IO.Path]::GetDirectoryName($script:exePath)) 'demo.txt' } else { $null }
    if ($demo -and [IO.File]::Exists($demo) -and ([IO.File]::ReadAllText($demo).Trim() -eq 'on')) {
        $rows = @(
            @('FH6 - Ram Chance Again.mp4', 'Done', '71% smaller', $C_DONE, 100, '5.16 GB  →  1.49 GB  ·  6 audio tracks kept'),
            @('FH6 - Jeff Gordon.mp4', 'Demo', '47%', $C_RUN, 47, '3.4x speed  ·  about 1:20 left  ·  3.10 GB  ·  1:48  ·  6 audio tracks'),
            @('FH6 - Vo Likes My Skin.mp4', 'Waiting', 'Queued', $C_WAIT, 0, '3.80 GB  ·  2:12  ·  6 audio tracks'),
            @('FH6 - Driving Issues.mp4', 'Waiting', 'Queued', $C_WAIT, 0, '1.18 GB  ·  0:41  ·  6 audio tracks'),
            @('Punch Sexy Girl and Friend.mkv', 'Failed', 'Failed', $C_FAIL, 0, 'FFmpeg: Could not open encoder  ·  double-click for the log'),
            @('FH6 - Ram Chance.mp4', 'Skipped', 'Already done', $C_SKIP, 100, 'Already compressed'))
        foreach ($r in $rows) {
            $it = New-Object RC.QueueItem
            $it.Name = $r[0]; $it.Path = 'demo:' + $r[0]; $it.Probed = $true; $it.Detail = $r[5]; $it.BaseDetail = $r[5]
            Set-State $it $r[1] $r[2] $r[3]; $it.Progress = $r[4]
            $script:items.Add($it)
        }
        $script:items[1].Selected = $true; $script:selected = $script:items[1]
        $script:savedBytes = [long]3670016000
    }
} catch { }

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
