# Okno programu w trzech krokach: dodaj filmy, analiza, konwersja.
# Praca na plikach jest w engine.ps1 i biegnie w osobnym wątku.
param([Parameter(ValueFromRemainingArguments)][string[]]$Files)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, System.Windows.Forms
Add-Type -TypeDefinition @'
using System.Collections.Concurrent; using System.ComponentModel; using System.Runtime.InteropServices;
namespace VC {
  public class Row : INotifyPropertyChanged {
    public event PropertyChangedEventHandler PropertyChanged;
    ConcurrentDictionary<string, object> d = new ConcurrentDictionary<string, object>();
    public object this[string k] {
      get { object v; return d.TryGetValue(k, out v) ? v : null; }
      set { d[k] = value; var h = PropertyChanged; if (h != null) h(this, new PropertyChangedEventArgs("Item[]")); }
    }
  }
  public static class Native { [DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint f);
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)] public static extern int SetCurrentProcessExplicitAppUserModelID(string id); }
}
'@

$Extensions = '.mp4', '.mov', '.mkv', '.m4v', '.avi', '.mts', '.m2ts', '.mxf', '.webm', '.wmv', '.mpg'

$S = [hashtable]::Synchronized(@{
        Rows = New-Object 'Collections.ObjectModel.ObservableCollection[VC.Row]'
        Status = 'Uruchamiam...'; Note = ''; Version = ''; Encoders = $null; Enc = $null
        Targets = @(98, 96, 93); Target = 96
        Convert = $false; Stop = $false; Quit = $false; Proc = $null; Fatal = $null
    })
. "$PSScriptRoot\engine.ps1"

[xml]$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Qnd Video Converter" Width="1120" Height="720" MinWidth="940" MinHeight="600" FontSize="14" Background="#F3F5F9" Foreground="#191919"
        AllowDrop="True" WindowStartupLocation="CenterScreen" UseLayoutRounding="True">
  <Window.Resources>
    <!-- Pasek w jednym odcieniu: jasny tor, ciemniejsze wypełnienie. Tag="live" dodaje przesuwający się połysk podczas pracy. -->
    <Style TargetType="ProgressBar">
      <Setter Property="Height" Value="10"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="ProgressBar">
          <Grid>
            <Border Name="PART_Track" Background="#DCE8F8" CornerRadius="5"/>
            <Grid Name="PART_Indicator" HorizontalAlignment="Left">
              <Border Name="Fill" CornerRadius="5">
                <Border.Background><LinearGradientBrush EndPoint="1,0"><GradientStop Color="#1F6FD0"/><GradientStop Color="#4A9BF0" Offset="1"/></LinearGradientBrush></Border.Background>
              </Border>
              <Border Name="Gloss" CornerRadius="5" Visibility="Collapsed">
                <Border.Background><LinearGradientBrush EndPoint="1,0">
                  <LinearGradientBrush.RelativeTransform><TranslateTransform X="-1"/></LinearGradientBrush.RelativeTransform>
                  <GradientStop Color="#00FFFFFF" Offset="0.2"/><GradientStop Color="#90FFFFFF" Offset="0.5"/><GradientStop Color="#00FFFFFF" Offset="0.8"/>
                </LinearGradientBrush></Border.Background>
              </Border>
              <Border Name="Runner" CornerRadius="5" Visibility="Collapsed">
                <Border.Background><LinearGradientBrush EndPoint="1,0">
                  <LinearGradientBrush.RelativeTransform><TranslateTransform X="-1"/></LinearGradientBrush.RelativeTransform>
                  <GradientStop Color="#001F6FD0" Offset="0.25"/><GradientStop Color="#FF1F6FD0" Offset="0.5"/><GradientStop Color="#001F6FD0" Offset="0.75"/>
                </LinearGradientBrush></Border.Background>
              </Border>
            </Grid>
          </Grid>
          <ControlTemplate.Triggers>
            <Trigger Property="Tag" Value="live"><Setter TargetName="Gloss" Property="Visibility" Value="Visible"/></Trigger>
            <Trigger Property="IsIndeterminate" Value="True">
              <Setter TargetName="Fill" Property="Visibility" Value="Collapsed"/>
              <Setter TargetName="Gloss" Property="Visibility" Value="Collapsed"/>
              <Setter TargetName="Runner" Property="Visibility" Value="Visible"/>
            </Trigger>
            <MultiTrigger>
              <MultiTrigger.Conditions><Condition Property="Tag" Value="live"/><Condition Property="IsVisible" Value="True"/></MultiTrigger.Conditions>
              <MultiTrigger.EnterActions><BeginStoryboard Name="Run"><Storyboard Timeline.DesiredFrameRate="30" RepeatBehavior="Forever">
                <DoubleAnimation Storyboard.TargetName="Gloss" Storyboard.TargetProperty="(Border.Background).(Brush.RelativeTransform).(TranslateTransform.X)" From="-1" To="1" Duration="0:0:1.8"/>
                <DoubleAnimation Storyboard.TargetName="Runner" Storyboard.TargetProperty="(Border.Background).(Brush.RelativeTransform).(TranslateTransform.X)" From="-1" To="1" Duration="0:0:1.8"/>
              </Storyboard></BeginStoryboard></MultiTrigger.EnterActions>
              <MultiTrigger.ExitActions><StopStoryboard BeginStoryboardName="Run"/></MultiTrigger.ExitActions>
            </MultiTrigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value></Setter>
    </Style>

    <Style TargetType="Button">
      <Setter Property="Background" Value="White"/><Setter Property="Foreground" Value="#1B5FB4"/><Setter Property="BorderBrush" Value="#C4D3E6"/>
      <Setter Property="FontWeight" Value="SemiBold"/><Setter Property="Padding" Value="16,7"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="Button">
          <Border Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="8" Padding="{TemplateBinding Padding}">
            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Opacity" Value="0.88"/></Trigger>
            <Trigger Property="IsPressed" Value="True"><Setter TargetName="B" Property="Opacity" Value="0.75"/></Trigger>
            <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.45"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value></Setter>
    </Style>
    <Style x:Key="Primary" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Background" Value="#1F6FD0"/><Setter Property="BorderBrush" Value="#1F6FD0"/><Setter Property="Foreground" Value="White"/>
    </Style>

    <Style TargetType="RadioButton">
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="RadioButton">
          <Border Name="B" Background="White" BorderBrush="#D9E0EA" BorderThickness="2" CornerRadius="10" Padding="14,10"><ContentPresenter/></Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="#9DBFE8"/></Trigger>
            <Trigger Property="IsChecked" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="#1F6FD0"/><Setter TargetName="B" Property="Background" Value="#EDF4FD"/></Trigger>
            <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.6"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value></Setter>
    </Style>

    <!-- Wykres kołowy: Tag to łuki z Get-Ring, Foreground to kolor pierwszego łuku, Content to napis w środku. -->
    <Style x:Key="Ring" TargetType="ContentControl">
      <Setter Property="Foreground" Value="#12A84B"/><Setter Property="Focusable" Value="False"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="ContentControl">
          <Viewbox><Grid Width="52" Height="52">
            <Ellipse Stroke="#E8ECF2" StrokeThickness="7"/>
            <Ellipse Stroke="#FBB315" StrokeThickness="7" RenderTransformOrigin="0.5,0.5"
                     StrokeDashArray="{Binding Tag[Rest], RelativeSource={RelativeSource TemplatedParent}, FallbackValue='0 100', TargetNullValue='0 100'}">
              <Ellipse.RenderTransform><TransformGroup><RotateTransform Angle="-90"/><ScaleTransform ScaleX="-1"/><RotateTransform Angle="-5.35"/></TransformGroup></Ellipse.RenderTransform>
            </Ellipse>
            <Ellipse Stroke="{TemplateBinding Foreground}" StrokeThickness="7" RenderTransformOrigin="0.5,0.5"
                     StrokeDashArray="{Binding Tag[Arc], RelativeSource={RelativeSource TemplatedParent}, FallbackValue='0 100', TargetNullValue='0 100'}">
              <Ellipse.RenderTransform><RotateTransform Angle="-90"/></Ellipse.RenderTransform>
            </Ellipse>
            <TextBlock Text="{TemplateBinding Content}" FontSize="12" FontWeight="SemiBold" Foreground="#191919" HorizontalAlignment="Center" VerticalAlignment="Center"/>
          </Grid></Viewbox>
        </ControlTemplate>
      </Setter.Value></Setter>
    </Style>

    <Style x:Key="Card" TargetType="Border">
      <Setter Property="Background" Value="White"/><Setter Property="BorderBrush" Value="#E1E6EE"/><Setter Property="BorderThickness" Value="1"/>
      <Setter Property="CornerRadius" Value="10"/><Setter Property="Padding" Value="16,12"/>
    </Style>
    <Style x:Key="Muted" TargetType="TextBlock"><Setter Property="Foreground" Value="#5B6472"/><Setter Property="FontSize" Value="12"/></Style>
    <Style x:Key="Big" TargetType="TextBlock"><Setter Property="FontSize" Value="24"/><Setter Property="FontWeight" Value="SemiBold"/></Style>
  </Window.Resources>

  <DockPanel Margin="18">
    <DockPanel DockPanel.Dock="Top" Margin="0,0,0,12" Height="36">
      <Button Name="More" Content="Dodaj kolejne filmy" DockPanel.Dock="Right" Visibility="Collapsed"/>
      <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
        <TextBlock Name="Step1" Text="1. Dodaj filmy" FontSize="16"/>
        <TextBlock Text="  ›  " FontSize="16" Foreground="#5B6472"/>
        <TextBlock Name="Step2" Text="2. Analiza" FontSize="16"/>
        <TextBlock Text="  ›  " FontSize="16" Foreground="#5B6472"/>
        <TextBlock Name="Step3" Text="3. Konwersja" FontSize="16"/>
      </StackPanel>
    </DockPanel>
    <TextBlock Name="Status" DockPanel.Dock="Bottom" Style="{StaticResource Muted}" Margin="2,10,0,0" TextWrapping="Wrap"/>

    <Border Name="Waiting" DockPanel.Dock="Bottom" Margin="0,8,0,0" Visibility="Collapsed" Style="{StaticResource Card}">
      <StackPanel>
        <DockPanel>
          <TextBlock Name="WaitingPercent" DockPanel.Dock="Right" Style="{StaticResource Big}"/>
          <TextBlock Name="WaitingText" FontSize="16" FontWeight="SemiBold" VerticalAlignment="Center"/>
        </DockPanel>
        <ProgressBar Name="WaitingBar" Tag="live" Margin="0,8" AutomationProperties.Name="Postęp analizy"/>
        <TextBlock Text="Opcje konwersji pojawią się po zakończeniu analizy." Style="{StaticResource Muted}"/>
      </StackPanel>
    </Border>

    <StackPanel Name="Options" DockPanel.Dock="Bottom" Margin="0,8,0,0" Visibility="Collapsed">
      <Border Style="{StaticResource Card}" Margin="0,0,0,10">
        <DockPanel>
          <ContentControl Name="TotalRing" DockPanel.Dock="Left" Style="{StaticResource Ring}" Width="92" Height="92" Margin="0,0,28,0" AutomationProperties.Name="Udział zwolnionego miejsca"/>
          <UniformGrid Columns="3" VerticalAlignment="Center">
            <StackPanel><TextBlock Text="Teraz" Style="{StaticResource Muted}"/><TextBlock Name="TotalNow" Style="{StaticResource Big}"/></StackPanel>
            <StackPanel>
              <StackPanel Orientation="Horizontal"><Ellipse Width="10" Height="10" Fill="#FBB315" Margin="0,0,6,0"/><TextBlock Text="Po konwersji" Style="{StaticResource Muted}"/></StackPanel>
              <TextBlock Name="TotalThen" Style="{StaticResource Big}"/>
            </StackPanel>
            <StackPanel>
              <StackPanel Orientation="Horizontal"><Ellipse Width="10" Height="10" Fill="#12A84B" Margin="0,0,6,0"/><TextBlock Text="Mniej o" Style="{StaticResource Muted}"/></StackPanel>
              <TextBlock Name="TotalSaved" Style="{StaticResource Big}"/>
            </StackPanel>
          </UniformGrid>
        </DockPanel>
      </Border>
      <DockPanel>
        <StackPanel DockPanel.Dock="Right" VerticalAlignment="Bottom" Width="230" Margin="12,0,0,0">
          <Label Content="_Koduje:" Target="{Binding ElementName=Encoder}" Padding="0,0,0,4" FontSize="12" Foreground="#5B6472"/>
          <ComboBox Name="Encoder" Height="30" VerticalContentAlignment="Center" ToolTip="Zmiana powtórzy analizę"/>
          <Button Name="Go" Content="Konwertuj" Height="42" Margin="0,8,0,0" FontSize="15" Style="{StaticResource Primary}"/>
        </StackPanel>
        <UniformGrid Name="Qualities" Columns="3">
          <RadioButton Name="Q98" GroupName="q" Tag="98" Margin="0,0,8,0" AutomationProperties.Name="Najlepsza">
            <StackPanel><TextBlock Text="Najlepsza" FontWeight="SemiBold"/><TextBlock Name="Size98" FontSize="20" FontWeight="SemiBold" Margin="0,2"/><TextBlock Name="Note98" Style="{StaticResource Muted}"/></StackPanel>
          </RadioButton>
          <RadioButton Name="Q96" GroupName="q" Tag="96" Margin="0,0,8,0" IsChecked="True" AutomationProperties.Name="Zalecana">
            <StackPanel><TextBlock Text="Zalecana" FontWeight="SemiBold"/><TextBlock Name="Size96" FontSize="20" FontWeight="SemiBold" Margin="0,2"/><TextBlock Name="Note96" Style="{StaticResource Muted}"/></StackPanel>
          </RadioButton>
          <RadioButton Name="Q93" GroupName="q" Tag="93" AutomationProperties.Name="Mniejszy plik">
            <StackPanel><TextBlock Text="Mniejszy plik" FontWeight="SemiBold"/><TextBlock Name="Size93" FontSize="20" FontWeight="SemiBold" Margin="0,2"/><TextBlock Name="Note93" Style="{StaticResource Muted}"/></StackPanel>
          </RadioButton>
        </UniformGrid>
      </DockPanel>
    </StackPanel>

    <Grid>
      <Border Name="Drop" BorderBrush="#A9BEDA" BorderThickness="2" CornerRadius="12" Background="White">
        <StackPanel VerticalAlignment="Center" HorizontalAlignment="Center">
          <TextBlock Text="Przeciągnij tu filmy lub cały folder" FontSize="20" FontWeight="SemiBold" HorizontalAlignment="Center"/>
          <TextBlock Text="Pliki zostają na Twoim dysku, a oryginały nie są zmieniane." Foreground="#5B6472" Margin="0,6,0,18" HorizontalAlignment="Center"/>
          <Button Name="Add" Content="Wybierz filmy" Padding="28,10" HorizontalAlignment="Center" Style="{StaticResource Primary}"/>
        </StackPanel>
      </Border>
      <ItemsControl Name="List" Visibility="Collapsed" Focusable="False">
        <ItemsControl.Template><ControlTemplate TargetType="ItemsControl"><ScrollViewer VerticalScrollBarVisibility="Auto" Focusable="False"><ItemsPresenter/></ScrollViewer></ControlTemplate></ItemsControl.Template>
        <ItemsControl.ItemTemplate><DataTemplate>
          <Border Style="{StaticResource Card}" Margin="0,0,0,8">
            <Grid>
              <Grid.ColumnDefinitions><ColumnDefinition Width="30"/><ColumnDefinition Width="*"/><ColumnDefinition Width="*"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
              <CheckBox VerticalAlignment="Center" IsChecked="{Binding [Selected], Mode=TwoWay}" IsEnabled="{Binding [CanSelect]}" AutomationProperties.Name="{Binding [Name]}"/>
              <StackPanel Grid.Column="1" VerticalAlignment="Center" Margin="0,0,24,0">
                <TextBlock Text="{Binding [Name]}" FontWeight="SemiBold" TextTrimming="CharacterEllipsis" ToolTip="{Binding [Path]}"/>
                <TextBlock Text="{Binding [Info]}" Style="{StaticResource Muted}" Margin="0,3,0,0" TextTrimming="CharacterEllipsis" ToolTip="{Binding [Info]}"/>
              </StackPanel>
              <DockPanel Grid.Column="2" Margin="0,0,24,0" ToolTip="Zielony: o tyle mniej. Żółty: tyle zostanie.">
                <ContentControl DockPanel.Dock="Left" Style="{StaticResource Ring}" Width="60" Height="60" Margin="0,0,14,0" Tag="{Binding [SizeRing]}" Content="{Binding [Saved]}"/>
                <StackPanel VerticalAlignment="Center">
                  <TextBlock><Run Text="{Binding [SizeNow], Mode=OneWay}" Foreground="#5B6472"/><Run Text="{Binding [SizeNew], Mode=OneWay}" FontWeight="SemiBold" FontSize="16"/></TextBlock>
                  <TextBlock Text="{Binding [Gain]}" Style="{StaticResource Muted}" Margin="0,3,0,0"/>
                </StackPanel>
              </DockPanel>
              <DockPanel Grid.Column="3">
              <ContentControl DockPanel.Dock="Left" Width="60" Height="60" Margin="0,0,14,0" Tag="{Binding [VmafRing]}" Content="{Binding [Vmaf]}" ToolTip="Jakość VMAF: 100 to obraz identyczny z oryginałem">
                <ContentControl.Style><Style TargetType="ContentControl" BasedOn="{StaticResource Ring}">
                  <Setter Property="Foreground" Value="#257DE0"/>
                  <Style.Triggers>
                    <DataTrigger Binding="{Binding [VmafRing]}" Value="{x:Null}"><Setter Property="Visibility" Value="Collapsed"/></DataTrigger>
                    <DataTrigger Binding="{Binding [State]}" Value="scanning"><Setter Property="Visibility" Value="Collapsed"/></DataTrigger>
                    <DataTrigger Binding="{Binding [State]}" Value="converting"><Setter Property="Visibility" Value="Collapsed"/></DataTrigger>
                  </Style.Triggers>
                </Style></ContentControl.Style>
              </ContentControl>
              <StackPanel VerticalAlignment="Center">
                <DockPanel MinHeight="24">
                  <TextBlock Text="{Binding [Clock]}" DockPanel.Dock="Right" Foreground="#5B6472" Margin="8,0,0,0" VerticalAlignment="Center"/>
                  <TextBlock Text="{Binding [State_]}" TextWrapping="Wrap" ToolTip="{Binding [State_]}" VerticalAlignment="Center"/>
                </DockPanel>
                <ProgressBar Tag="live" Value="{Binding [Progress], Mode=OneWay}" IsIndeterminate="{Binding [Busy], Mode=OneWay}" Margin="0,5,0,0" AutomationProperties.Name="Postęp">
                  <ProgressBar.Style><Style TargetType="ProgressBar" BasedOn="{StaticResource {x:Type ProgressBar}}">
                    <Setter Property="Visibility" Value="Collapsed"/>
                    <Style.Triggers>
                      <DataTrigger Binding="{Binding [State]}" Value="scanning"><Setter Property="Visibility" Value="Visible"/></DataTrigger>
                      <DataTrigger Binding="{Binding [State]}" Value="converting"><Setter Property="Visibility" Value="Visible"/></DataTrigger>
                    </Style.Triggers>
                  </Style></ProgressBar.Style>
                </ProgressBar>
              </StackPanel>
              </DockPanel>
            </Grid>
          </Border>
        </DataTemplate></ItemsControl.ItemTemplate>
      </ItemsControl>
    </Grid>
  </DockPanel>
</Window>
'@
# Własna ikona na pasku zadań zamiast ikony PowerShella.
[void][VC.Native]::SetCurrentProcessExplicitAppUserModelID('quendae.VideoConverter')
$win = [Windows.Markup.XamlReader]::Load((New-Object Xml.XmlNodeReader $xaml))
$win.Icon = [Windows.Media.Imaging.BitmapFrame]::Create([Uri]"$PSScriptRoot\icon.ico")
$ui = @{}
foreach ($n in $xaml.SelectNodes('//*[@Name]').Name) { $ui[$n] = $win.FindName($n) }
$ui.List.ItemsSource = $S.Rows


# ---------- wątek roboczy ----------
$worker = {
    param($S, $Root)
    try {
        . "$Root\engine.ps1"
        Update-FFmpeg
        $S.Encoders = @(Get-Encoders)
        if (-not $S.Encoders.Count) { throw 'Żaden koder nie działa na tym komputerze' }
        $S.Enc = $S.Encoders[0]
    }
    catch { $S.Fatal = $_.Exception.Message; return }

    function Read-Info($r) {
        $i = Get-VideoInfo $r['Path']
        $r['VideoInfo'] = $i
        $codec = @{ h264 = 'H.264'; hevc = 'H.265/HEVC'; av1 = 'AV1'; prores = 'ProRes'; mpeg2video = 'MPEG-2'; dnxhd = 'DNxHD' }[$i.Codec]
        $r['Info'] = '{0} · {1}×{2} · {3:N0} kl./s · {4:N1} Mb/s' -f $(if ($codec) { $codec } else { $i.Codec }), $i.Width, $i.Height, $i.Fps, $i.Mbps
        $r['SizeNow'] = Format-Size $i.Size
        $r['Size'] = [double]$i.Size
        $r['Estimate'] = [double]$i.Size
    }

    function Start-Scan($r) {
        $r['Started'] = [DateTime]::Now; $r['Busy'] = $true; $r['State'] = 'scanning'
        $enc = $S.Enc
        $r['Options'] = @(Find-Options $r['Path'] $r['VideoInfo'] $enc $S.Targets {
                param($share, $stage)
                [void][VC.Native]::SetThreadExecutionState(1)
                $r['Progress'] = [double](100 * $share)
                $r['Busy'] = $share -eq 0
                $r['State_'] = 'Analiza {0:N0}% · {1}' -f (100 * $share), $stage
            })
        $r['EncUsed'] = $enc; $r['Progress'] = [double]0
        Show-Option $r
        if ($r['After'] -le 85) { $r['Selected'] = $true }
        $r['State'] = 'ready'
    }

    function Start-Convert($r) {
        $r['Started'] = [DateTime]::Now; $r['Busy'] = $true; $r['State_'] = 'Konwertuję...'; $r['State'] = 'converting'; $r['CanSelect'] = $false
        $clock = [Diagnostics.Stopwatch]::StartNew()
        $new = Convert-Video $r['Path'] $r['VideoInfo'] $r['EncUsed'] $r['Q'] {
            param($f)
            [void][VC.Native]::SetThreadExecutionState(1)
            $r['Progress'] = [double](100 * $f); $r['Busy'] = $false
            $r['State_'] = if ($f -ge 0.999) { 'Kończę zapis pliku...' }
            elseif ($f -gt 0.002) {
                $left = [TimeSpan]::FromSeconds($clock.Elapsed.TotalSeconds * (1 - $f) / $f)
                'Konwertuję {0:N0}% · zostało ok. {1}:{2:00}:{3:00}' -f (100 * $f), [Math]::Floor($left.TotalHours), $left.Minutes, $left.Seconds
            }
            else { 'Konwertuję...' }
        }
        $r['Estimate'] = [double]$new.Size; $r['After'] = [double](100 * $new.Size / $r['Size'])
        $r['SizeNew'] = "  →  $(Format-Size $new.Size)"; $r['Saved'] = '−{0:N0}%' -f (100 - $r['After']); $r['SizeRing'] = Get-Ring (1 - $r['After'] / 100)
        $r['State_'] = "Gotowe w $([int]$clock.Elapsed.TotalMinutes) min · oryginał bez zmian"
        $r['Progress'] = [double]100; $r['Selected'] = $false; $r['State'] = 'done'
    }

    while (-not $S.Quit) {
        $rows = @(for ($n = 0; $n -lt $S.Rows.Count; $n++) { $S.Rows[$n] })
        # Najpierw szybki odczyt parametrów wszystkich plików, potem dłuższe analizy.
        $r = $rows | Where-Object { $_['State'] -eq 'new' } | Sort-Object { [bool]$_['VideoInfo'] } | Select-Object -First 1
        $convert = $false
        if (-not $r -and $S.Convert) {
            $r = $rows | Where-Object { $_['Selected'] -and $_['State'] -in 'ready', 'skip' } | Select-Object -First 1
            if ($r) { $convert = $true } else { $S.Convert = $false }
        }
        if (-not $r) { Start-Sleep -Milliseconds 200; continue }
        try {
            if ($convert) {
                if (-not $r['Options']) { Start-Scan $r }
                Start-Convert $r
            }
            elseif (-not $r['VideoInfo']) { Read-Info $r }
            elseif (Test-Path -LiteralPath (Get-OutputPath $r['Path'])) {
                $r['State_'] = 'Już przekonwertowany (plik - HEVC istnieje)'; $r['State'] = 'done'; $r['CanSelect'] = $false
            }
            # Poniżej 0,1 bita na piksel plik jest już mocno skompresowany.
            elseif ($r['VideoInfo'].Bpp -lt 0.1) { $r['State_'] = 'Już mały, nie ma czego poprawiać'; $r['After'] = [double]100; $r['State'] = 'skip' }
            else { Start-Scan $r }
        }
        catch {
            $r['Progress'] = [double]0; $r['Busy'] = $false
            if ($S.Stop) {
                $S.Stop = $false
                $r['CanSelect'] = $true
                if ($r['Options']) { $r['State_'] = 'Zatrzymano'; $r['State'] = 'ready' } else { $r['State_'] = 'Czeka na analizę'; $r['State'] = 'new' }
            }
            else { $r['State_'] = "Błąd: $($_.Exception.Message)"; $r['State'] = 'error'; $r['Selected'] = $false; $r['CanSelect'] = $false }
        }
    }
    if (Test-Path $Work) { Remove-Item $Work -Recurse -Force }
}
$rs = [runspacefactory]::CreateRunspace(); $rs.Open()
$ps = [powershell]::Create(); $ps.Runspace = $rs
[void]$ps.AddScript($worker.ToString()).AddArgument($S).AddArgument($PSScriptRoot)
$job = $ps.BeginInvoke()

# ---------- okno ----------
function Stop-Work { $S.Stop = $true; try { $S.Proc.Kill() } catch { } }

function Add-Files([string[]]$Paths) {
    foreach ($p in $Paths) {
        if (Test-Path -LiteralPath $p -PathType Container) {
            Add-Files (Get-ChildItem -LiteralPath $p -File | Where-Object { $_.Extension -in $Extensions } | ForEach-Object FullName)
            continue
        }
        if (-not (Test-Path -LiteralPath $p) -or [IO.Path]::GetExtension($p) -notin $Extensions -or ($S.Rows | Where-Object { $_['Path'] -eq $p })) { continue }
        $r = New-Object VC.Row
        $r['Path'] = $p; $r['Name'] = [IO.Path]::GetFileName($p); $r['State_'] = 'Czeka na analizę'; $r['CanSelect'] = $true
        $r['Selected'] = $false; $r['After'] = [double]0; $r['Progress'] = [double]0; $r['Busy'] = $false; $r['State'] = 'new'
        $S.Rows.Add($r)
    }
    Update-View
}

function Update-View {
    $rows = @($S.Rows)
    $todo = @($rows | Where-Object { $_['State'] -in 'new', 'scanning' })
    # Podczas konwersji zostajemy w kroku 3, nawet gdy ręcznie zaznaczony mały plik jest jeszcze analizowany.
    $step = if (-not $rows.Count) { 1 } elseif ($todo.Count -and -not $S.Convert) { 2 } else { 3 }
    # Licznik tyka z okna, więc widać, że program pracuje, także gdy ffmpeg dopiero wczytuje plik.
    foreach ($r in $rows) {
        $r['Clock'] = if ($r['State'] -in 'scanning', 'converting') { ([DateTime]::Now - $r['Started']).ToString('h\:mm\:ss') } else { '' }
    }
    $show = { param($on) if ($on) { 'Visible' } else { 'Collapsed' } }
    $ui.Drop.Visibility = & $show ($step -eq 1)
    $ui.List.Visibility = & $show ($step -gt 1)
    $ui.Waiting.Visibility = & $show ($step -eq 2)
    $ui.Options.Visibility = & $show ($step -eq 3)
    $ui.More.Visibility = & $show ($step -gt 1)
    $ui.More.IsEnabled = $ui.Qualities.IsEnabled = $ui.Encoder.IsEnabled = -not $S.Convert
    foreach ($n in 1..3) {
        $ui["Step$n"].FontWeight = if ($n -eq $step) { 'Bold' } else { 'Normal' }
        $ui["Step$n"].Foreground = if ($n -eq $step) { '#1F57C3' } else { '#5B6472' }
    }

    if ($S.Fatal) { $ui.Status.Text = "Błąd: $($S.Fatal)"; $ui.Status.Foreground = 'Firebrick'; $ui.Go.IsEnabled = $false; return }
    if (-not $S.Enc) { $ui.Status.Text = $S.Status; $ui.WaitingText.Text = $S.Status; $ui.WaitingBar.IsIndeterminate = $true; return }
    $ui.WaitingBar.IsIndeterminate = $false
    if (-not $ui.Encoder.Items.Count) {
        $S.Encoders | ForEach-Object { [void]$ui.Encoder.Items.Add($_.Name) }
        $ui.Encoder.SelectedIndex = 0
    }
    $ui.Status.Text = "$($S.Version)$(if ($S.Note) { " ($($S.Note))" }) · nowy plik nazwa - HEVC.mp4 powstaje obok oryginału"
    if ($step -eq 2) {
        # Pominięte pliki nie są pracą, więc nie zawyżają procentu.
        $ready = @($rows | Where-Object { $_['State'] -eq 'ready' }).Count
        $all = $ready + $todo.Count
        $share = (100 * $ready + ($todo | ForEach-Object { $_['Progress'] } | Measure-Object -Sum).Sum) / $all
        $ui.WaitingBar.Value = $share
        $ui.WaitingPercent.Text = '{0:N0}%' -f $share
        $ui.WaitingText.Text = "Analizuję film $($ready + 1) z $all"
    }
    if ($step -ne 3) { return }

    $picked = @($rows | Where-Object { $_['Selected'] })
    $ui.Go.Content = if ($S.Convert) { 'Zatrzymaj' } else { 'Konwertuj' }
    $ui.Go.IsEnabled = $S.Convert -or $picked.Count
    $known = @($picked | Where-Object { $_['Options'] })
    foreach ($t in $S.Targets) {
        $size = '–'; $note = 'zaznacz film na liście'
        if ($known.Count) {
            $now = ($known | ForEach-Object { $_['Size'] } | Measure-Object -Sum).Sum
            $then = ($known | ForEach-Object { ($_['Options'] | Where-Object Target -eq $t).Size } | Measure-Object -Sum).Sum
            $size = "ok. $(Format-Size $then)"; $note = 'VMAF min. {0} · −{1:N0}%' -f $t, (100 - 100 * $then / $now)
        }
        $ui["Size$t"].Text = $size; $ui["Note$t"].Text = $note
    }
    # Podsumowanie: zaznaczone i już gotowe w tej sesji.
    $count = @($known) + @($rows | Where-Object { $_['State'] -eq 'done' -and $_['Options'] })
    if ($count.Count) {
        $now = ($count | ForEach-Object { $_['Size'] } | Measure-Object -Sum).Sum
        $then = ($count | ForEach-Object { $_['Estimate'] } | Measure-Object -Sum).Sum
        $ui.TotalNow.Text = Format-Size $now
        $ui.TotalThen.Text = "$(if ($known.Count) { 'ok. ' })$(Format-Size $then)"
        $ui.TotalSaved.Text = Format-Size ($now - $then)
        $ui.TotalRing.Tag = Get-Ring (1 - $then / $now); $ui.TotalRing.Content = '−{0:N0}%' -f (100 - 100 * $then / $now)
    }
    else { $ui.TotalNow.Text = $ui.TotalThen.Text = $ui.TotalSaved.Text = '–'; $ui.TotalRing.Tag = $ui.TotalRing.Content = $null }
}

$pick = {
    $d = New-Object Microsoft.Win32.OpenFileDialog
    $d.Multiselect = $true
    $d.Filter = 'Filmy|' + (($Extensions | ForEach-Object { "*$_" }) -join ';')
    if ($d.ShowDialog($win)) { Add-Files $d.FileNames }
}
$ui.Add.Add_Click($pick)
$ui.More.Add_Click($pick)
$win.Add_Drop({ if (-not $S.Convert -and $_.Data.GetDataPresent('FileDrop')) { Add-Files $_.Data.GetData('FileDrop') } })
foreach ($t in $S.Targets) {
    $ui["Q$t"].Add_Checked({
            $S.Target = [int]$this.Tag
            $S.Rows | Where-Object { $_['State'] -eq 'ready' } | ForEach-Object { Show-Option $_ }
            Update-View
        })
}
# Każdy koder ma inną skalę jakości, więc po zmianie analiza musi pójść od nowa.
$ui.Encoder.Add_SelectionChanged({
        $new = $S.Encoders[$ui.Encoder.SelectedIndex]
        if ($new.Id -eq $S.Enc.Id) { return }
        $S.Enc = $new
        foreach ($r in $S.Rows) {
            if ($r['State'] -ne 'ready') { continue }
            $r['Options'] = $null; $r['State_'] = 'Czeka na analizę'; $r['After'] = [double]0; $r['SizeNew'] = $r['Saved'] = $r['SizeRing'] = $r['VmafRing'] = $r['Gain'] = $null; $r['Selected'] = $false; $r['State'] = 'new'
        }
    })
$ui.Go.Add_Click({ if ($S.Convert) { $S.Convert = $false; Stop-Work } else { $S.Convert = $true }; Update-View })

$timer = New-Object Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromMilliseconds(300)
$timer.Add_Tick({ Update-View })
$timer.Start()

$win.Add_Closing({
        if ($S.Convert -and [Windows.MessageBox]::Show($win, 'Trwa konwersja. Przerwać i zamknąć?', 'Qnd Video Converter', 'YesNo', 'Warning') -ne 'Yes') { $_.Cancel = $true; return }
        $S.Quit = $true; Stop-Work
    })

if ($Files) { Add-Files $Files }
[void]$win.ShowDialog()
$timer.Stop()
[void]$job.AsyncWaitHandle.WaitOne(5000)
