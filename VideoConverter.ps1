# Okno programu. Cala praca na plikach jest w engine.ps1 i biegnie w osobnym watku.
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
  public static class Native { [DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint f); }
}
'@

$Targets = [ordered]@{ 'Najlepsza' = 98; 'Zalecana' = 96; 'Mniejszy plik' = 93 }
$Extensions = '.mp4', '.mov', '.mkv', '.m4v', '.avi', '.mts', '.m2ts', '.mxf', '.webm', '.wmv', '.mpg'

$S = [hashtable]::Synchronized(@{
        Rows = New-Object 'Collections.ObjectModel.ObservableCollection[VC.Row]'
        Status = 'Uruchamiam...'; Note = ''; Version = ''; Encoders = $null; Enc = $null; Target = 96
        Convert = $false; Stop = $false; Quit = $false; Proc = $null; Fatal = $null
    })

[xml]$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Video Converter" Width="1120" Height="600" MinWidth="900" MinHeight="400" FontSize="14" Background="#F6F7F9"
        AllowDrop="True" WindowStartupLocation="CenterScreen">
  <DockPanel Margin="16">
    <DockPanel DockPanel.Dock="Top" Margin="0,0,0,12">
      <Button Name="Add" Content="Dodaj filmy" Padding="16,8" DockPanel.Dock="Left"/>
      <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
        <Label Content="_Jakość:" Target="{Binding ElementName=Quality}" VerticalAlignment="Center"/>
        <ComboBox Name="Quality" Width="140" VerticalContentAlignment="Center" Margin="4,0,16,0"/>
        <Label Content="_Koduje:" Target="{Binding ElementName=Encoder}" VerticalAlignment="Center"/>
        <ComboBox Name="Encoder" Width="230" VerticalContentAlignment="Center" IsEnabled="False"/>
      </StackPanel>
    </DockPanel>
    <DockPanel DockPanel.Dock="Bottom" Margin="0,12,0,0">
      <Button Name="Go" Content="Konwertuj" Padding="28,10" DockPanel.Dock="Right" FontWeight="SemiBold" IsEnabled="False"/>
      <StackPanel Margin="0,0,16,0">
        <TextBlock Name="Total" FontWeight="SemiBold" Text="Przeciągnij tu filmy albo kliknij Dodaj filmy"/>
        <ProgressBar Name="TotalBar" Height="10" Margin="0,6" Foreground="#2E9E5B" Background="#D5DAE1" BorderThickness="0"/>
        <TextBlock Name="Status" Foreground="#5B6472"/>
      </StackPanel>
    </DockPanel>
    <ListView Name="List" HorizontalContentAlignment="Stretch" BorderBrush="#D5DAE1">
      <ListView.ItemContainerStyle><Style TargetType="ListViewItem"><Setter Property="HorizontalContentAlignment" Value="Stretch"/></Style></ListView.ItemContainerStyle>
      <ListView.View>
        <GridView>
          <GridViewColumn Width="36"><GridViewColumn.CellTemplate><DataTemplate>
            <CheckBox IsChecked="{Binding [Selected], Mode=TwoWay}" IsEnabled="{Binding [CanSelect]}" AutomationProperties.Name="{Binding [Name]}"/>
          </DataTemplate></GridViewColumn.CellTemplate></GridViewColumn>
          <GridViewColumn Header="Film" Width="330"><GridViewColumn.CellTemplate><DataTemplate>
            <StackPanel Margin="0,6">
              <TextBlock Text="{Binding [Name]}" FontWeight="SemiBold" TextTrimming="CharacterEllipsis" ToolTip="{Binding [Path]}"/>
              <TextBlock Text="{Binding [Info]}" Foreground="#5B6472" FontSize="12"/>
            </StackPanel>
          </DataTemplate></GridViewColumn.CellTemplate></GridViewColumn>
          <GridViewColumn Header="Rozmiar: teraz (szary) i po konwersji (zielony)" Width="330"><GridViewColumn.CellTemplate><DataTemplate>
            <StackPanel Margin="0,6">
              <ProgressBar Value="{Binding [After], Mode=OneWay}" Height="12" Foreground="#2E9E5B" Background="#C3CAD4" BorderThickness="0"/>
              <TextBlock Text="{Binding [SizeText]}" FontSize="12" Margin="0,3,0,0"/>
            </StackPanel>
          </DataTemplate></GridViewColumn.CellTemplate></GridViewColumn>
          <GridViewColumn Header="Ocena i postęp" Width="340"><GridViewColumn.CellTemplate><DataTemplate>
            <StackPanel Margin="0,6">
              <TextBlock Text="{Binding [State_]}" TextWrapping="Wrap" ToolTip="{Binding [State_]}"/>
              <ProgressBar Value="{Binding [Progress], Mode=OneWay}" Height="6" Margin="0,4,0,0" BorderThickness="0" Background="#E6E9EE" Foreground="#2F6FDE"/>
            </StackPanel>
          </DataTemplate></GridViewColumn.CellTemplate></GridViewColumn>
        </GridView>
      </ListView.View>
    </ListView>
  </DockPanel>
</Window>
'@
$win = [Windows.Markup.XamlReader]::Load((New-Object Xml.XmlNodeReader $xaml))
$ui = @{}
foreach ($n in 'Add', 'Quality', 'Encoder', 'Go', 'Total', 'TotalBar', 'Status', 'List') { $ui[$n] = $win.FindName($n) }
$ui.List.ItemsSource = $S.Rows
$Targets.Keys | ForEach-Object { [void]$ui.Quality.Items.Add($_) }
$ui.Quality.SelectedItem = 'Zalecana'

# ---------- watek roboczy ----------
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

    function Format-GB([double]$b) { if ($b -ge 1e9) { '{0:N1} GB' -f ($b / 1e9) } else { '{0:N0} MB' -f ($b / 1e6) } }

    function Read-Info($r) {
        $i = Get-VideoInfo $r['Path']
        $r['VideoInfo'] = $i
        $codec = @{ h264 = 'H.264'; hevc = 'H.265/HEVC'; av1 = 'AV1'; prores = 'ProRes'; mpeg2video = 'MPEG-2'; dnxhd = 'DNxHD' }[$i.Codec]
        $r['Info'] = '{0} · {1}×{2} · {3:N0} kl./s · {4:N1} Mb/s' -f $(if ($codec) { $codec } else { $i.Codec }), $i.Width, $i.Height, $i.Fps, $i.Mbps
        $r['SizeText'] = Format-GB $i.Size
        $r['Size'] = [double]$i.Size
        $r['Estimate'] = [double]$i.Size
    }

    function Start-Scan($r) {
        $r['State'] = 'scanning'
        $i = $r['VideoInfo']
        $enc = $S.Enc; $try = @{ N = 0 }
        $found = Find-Quality $r['Path'] $i $enc $S.Target {
            $try.N++
            [void][VC.Native]::SetThreadExecutionState(1)
            $r['State_'] = "Skanuję: próba $($try.N) z 3-4, sprawdzam jakość na próbkach"
            $r['Progress'] = [double](100 * ($try.N - 1) / 4)
        }
        $est = [Math]::Min([double]$i.Size, ($found.Mbps + 0.32) * 1e6 / 8 * $i.Seconds)
        $pct = 100 * $est / $i.Size
        $r['Q'] = $found.Q; $r['EncUsed'] = $enc
        $r['Estimate'] = [double]$est; $r['After'] = [double]$pct; $r['Progress'] = [double]0
        $r['SizeText'] = '{0} → ok. {1} (−{2:N0}%)' -f (Format-GB $i.Size), (Format-GB $est), (100 - $pct)
        $gain = if ($pct -gt 85) { 'Nie warto konwertować' } elseif ($pct -gt 50) { 'Średni zysk' } else { 'Duży zysk' }
        $r['State_'] = '{0} · jakość {1:N0}/100 (VMAF)' -f $gain, $found.Vmaf
        $r['Selected'] = $r['Forced'] -or $pct -le 85
        $r['State'] = 'ready'
    }

    function Start-Convert($r) {
        $r['State'] = 'converting'; $r['CanSelect'] = $false
        $clock = [Diagnostics.Stopwatch]::StartNew()
        $new = Convert-Video $r['Path'] $r['VideoInfo'] $r['EncUsed'] $r['Q'] {
            param($f)
            [void][VC.Native]::SetThreadExecutionState(1)
            $r['Progress'] = [double](100 * $f)
            $r['State_'] = if ($f -ge 0.999) { 'Kończę zapis pliku...' }
            elseif ($f -gt 0.002) {
                $left = [TimeSpan]::FromSeconds($clock.Elapsed.TotalSeconds * (1 - $f) / $f)
                'Konwertuję {0:N0}% · zostało ok. {1}:{2:00}:{3:00}' -f (100 * $f), [Math]::Floor($left.TotalHours), $left.Minutes, $left.Seconds
            }
            else { 'Konwertuję...' }
        }
        $r['Estimate'] = [double]$new.Size; $r['After'] = [double](100 * $new.Size / $r['Size'])
        $r['SizeText'] = '{0} → {1} (−{2:N0}%)' -f (Format-GB $r['Size']), (Format-GB $new.Size), (100 - $r['After'])
        $r['State_'] = "Gotowe w $([int]$clock.Elapsed.TotalMinutes) min · oryginał bez zmian"
        $r['Progress'] = [double]100; $r['Selected'] = $false; $r['State'] = 'done'
    }

    while (-not $S.Quit) {
        $rows = @(for ($n = 0; $n -lt $S.Rows.Count; $n++) { $S.Rows[$n] })
        # Najpierw szybki odczyt parametrów wszystkich plików, potem dłuższe skany.
        $r = $rows | Where-Object { $_['State'] -eq 'new' } | Sort-Object { [bool]$_['VideoInfo'] } | Select-Object -First 1
        $convert = $false
        if (-not $r -and $S.Convert) {
            $r = $rows | Where-Object { $_['Selected'] -and $_['State'] -in 'ready', 'skip' } | Select-Object -First 1
            if ($r) { $convert = $true } else { $S.Convert = $false }
        }
        if (-not $r) { Start-Sleep -Milliseconds 200; continue }
        try {
            if ($convert) {
                if ($null -eq $r['Q']) { $r['Forced'] = $true; Start-Scan $r }
                Start-Convert $r
            }
            else {
                if (-not $r['VideoInfo']) { Read-Info $r }
                elseif (Test-Path -LiteralPath (Get-OutputPath $r['Path'])) {
                    $r['State_'] = 'Już przekonwertowany (plik - HEVC istnieje)'; $r['State'] = 'done'; $r['CanSelect'] = $false
                }
                # Ponizej 0,1 bita na piksel plik jest juz mocno skompresowany.
                elseif ($r['VideoInfo'].Bpp -lt 0.1) { $r['State_'] = 'Już mały, nie ma czego poprawiać'; $r['After'] = [double]100; $r['State'] = 'skip' }
                else { Start-Scan $r }
            }
        }
        catch {
            $r['Progress'] = [double]0
            if ($S.Stop) {
                $S.Stop = $false
                $r['CanSelect'] = $true
                if ($null -ne $r['Q']) { $r['State_'] = 'Zatrzymano'; $r['State'] = 'ready' } else { $r['State'] = 'new' }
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
        $r['Path'] = $p; $r['Name'] = [IO.Path]::GetFileName($p); $r['State_'] = 'Czeka na skan'; $r['CanSelect'] = $true
        $r['Selected'] = $false; $r['After'] = [double]0; $r['Progress'] = [double]0; $r['State'] = 'new'
        $S.Rows.Add($r)
    }
}

# Nowa jakosc albo koder: stare prognozy sa niewazne.
function Reset-Scan {
    $busy = $false
    foreach ($r in $S.Rows) {
        if ($r['State'] -eq 'scanning') { $busy = $true }
        if ($null -ne $r['Q'] -and $r['State'] -eq 'ready') { $r['Q'] = $null; $r['State_'] = 'Czeka na skan'; $r['After'] = [double]0; $r['Selected'] = $false; $r['State'] = 'new' }
    }
    if ($busy) { Stop-Work }
}

$ui.Add.Add_Click({
        $d = New-Object Microsoft.Win32.OpenFileDialog
        $d.Multiselect = $true
        $d.Filter = 'Filmy|' + (($Extensions | ForEach-Object { "*$_" }) -join ';')
        if ($d.ShowDialog($win)) { Add-Files $d.FileNames }
    })
$win.Add_Drop({ if ($_.Data.GetDataPresent('FileDrop')) { Add-Files $_.Data.GetData('FileDrop') } })
$ui.Quality.Add_SelectionChanged({ $S.Target = $Targets[[string]$ui.Quality.SelectedItem]; Reset-Scan })
$ui.Encoder.Add_SelectionChanged({
        $new = $S.Encoders[$ui.Encoder.SelectedIndex]
        if ($new.Id -ne $S.Enc.Id) { $S.Enc = $new; Reset-Scan }
    })
$ui.Go.Add_Click({ if ($S.Convert) { $S.Convert = $false; Stop-Work } else { $S.Convert = $true } })

$timer = New-Object Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromMilliseconds(300)
$timer.Add_Tick({
        if ($S.Fatal) { $ui.Status.Text = "Błąd: $($S.Fatal)"; $ui.Status.Foreground = 'Firebrick'; $ui.Go.IsEnabled = $false; return }
        if (-not $S.Enc) { $ui.Status.Text = $S.Status; return }
        if (-not $ui.Encoder.Items.Count) {
            $S.Encoders | ForEach-Object { [void]$ui.Encoder.Items.Add($_.Name) }
            $ui.Encoder.SelectedIndex = 0
        }
        $picked = @($S.Rows | Where-Object { $_['Selected'] })
        $ui.Go.Content = if ($S.Convert) { 'Zatrzymaj' } else { 'Konwertuj' }
        $ui.Go.IsEnabled = $S.Convert -or ($picked.Count -and -not ($S.Rows | Where-Object { $_['State'] -in 'new', 'scanning' }))
        $ui.Quality.IsEnabled = $ui.Encoder.IsEnabled = -not $S.Convert
        $ui.Status.Text = "$($S.Version)$(if ($S.Note) { " ($($S.Note))" }) · nowy plik nazwa - HEVC.mp4 powstaje obok oryginału"
        # Podsumowanie: zaznaczone i juz gotowe.
        $count = @($S.Rows | Where-Object { ($_['Selected'] -or $_['State'] -eq 'done') -and $null -ne $_['Q'] })
        if ($count) {
            $now = ($count | ForEach-Object { $_['Size'] } | Measure-Object -Sum).Sum
            $after = ($count | ForEach-Object { $_['Estimate'] } | Measure-Object -Sum).Sum
            $ui.Total.Text = 'Razem: {0:N1} GB → ok. {1:N1} GB, mniej o {2:N1} GB' -f ($now / 1e9), ($after / 1e9), (($now - $after) / 1e9)
            $ui.TotalBar.Value = 100 * $after / $now
        }
        elseif ($S.Rows.Count) { $ui.Total.Text = 'Nic nie jest zaznaczone do konwersji'; $ui.TotalBar.Value = 0 }
    })
$timer.Start()

$win.Add_Closing({
        if ($S.Convert -and [Windows.MessageBox]::Show($win, 'Trwa konwersja. Przerwać i zamknąć?', 'Video Converter', 'YesNo', 'Warning') -ne 'Yes') { $_.Cancel = $true; return }
        $S.Quit = $true; Stop-Work
    })

if ($Files) { Add-Files $Files }
[void]$win.ShowDialog()
$timer.Stop()
[void]$job.AsyncWaitHandle.WaitOne(5000)
