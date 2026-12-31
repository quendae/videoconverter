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
  public static class Native { [DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint f); }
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
        Title="Video Converter" Width="1120" Height="680" MinWidth="900" MinHeight="520" FontSize="14" Background="#F6F7F9"
        AllowDrop="True" WindowStartupLocation="CenterScreen">
  <DockPanel Margin="16">
    <DockPanel DockPanel.Dock="Top" Margin="0,0,0,12" Height="36">
      <Button Name="More" Content="Dodaj kolejne filmy" Padding="14,6" DockPanel.Dock="Right" Visibility="Collapsed"/>
      <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
        <TextBlock Name="Step1" Text="1. Dodaj filmy" FontSize="16"/>
        <TextBlock Text="  ›  " FontSize="16" Foreground="#5B6472"/>
        <TextBlock Name="Step2" Text="2. Analiza" FontSize="16"/>
        <TextBlock Text="  ›  " FontSize="16" Foreground="#5B6472"/>
        <TextBlock Name="Step3" Text="3. Konwersja" FontSize="16"/>
      </StackPanel>
    </DockPanel>
    <TextBlock Name="Status" DockPanel.Dock="Bottom" Foreground="#5B6472" Margin="0,10,0,0" TextWrapping="Wrap"/>

    <StackPanel Name="Waiting" DockPanel.Dock="Bottom" Margin="0,14,0,0" Visibility="Collapsed">
      <DockPanel>
        <TextBlock Name="WaitingPercent" DockPanel.Dock="Right" FontSize="20" FontWeight="SemiBold" Foreground="#1F57C3"/>
        <TextBlock Name="WaitingText" FontSize="16" FontWeight="SemiBold" VerticalAlignment="Bottom"/>
      </DockPanel>
      <ProgressBar Name="WaitingBar" Height="16" Margin="0,8,0,6" Foreground="#2F6FDE" Background="#D5DAE1" BorderThickness="0" AutomationProperties.Name="Postęp analizy"/>
      <TextBlock Text="Opcje konwersji pojawią się po zakończeniu analizy." Foreground="#5B6472" Margin="0,2,0,0"/>
    </StackPanel>

    <DockPanel Name="Options" DockPanel.Dock="Bottom" Margin="0,14,0,0" Visibility="Collapsed">
      <StackPanel DockPanel.Dock="Right" VerticalAlignment="Bottom" Width="230" Margin="16,0,0,0">
        <Label Content="_Koduje:" Target="{Binding ElementName=Encoder}" Padding="0,0,0,4"/>
        <ComboBox Name="Encoder" Height="30" VerticalContentAlignment="Center" ToolTip="Zmiana powtórzy analizę"/>
        <Button Name="Go" Content="Konwertuj" Height="44" Margin="0,10,0,0" FontWeight="SemiBold"/>
      </StackPanel>
      <StackPanel>
        <UniformGrid Name="Qualities" Columns="3">
          <RadioButton Name="Q98" GroupName="q" Tag="98" Margin="0,0,8,0" VerticalContentAlignment="Top"/>
          <RadioButton Name="Q96" GroupName="q" Tag="96" Margin="0,0,8,0" IsChecked="True"/>
          <RadioButton Name="Q93" GroupName="q" Tag="93"/>
        </UniformGrid>
        <ProgressBar Name="TotalBar" Height="10" Margin="0,14,0,6" Foreground="#2E9E5B" Background="#D5DAE1" BorderThickness="0"/>
        <TextBlock Name="Total" FontWeight="SemiBold"/>
      </StackPanel>
    </DockPanel>

    <Grid>
      <Border Name="Drop" BorderBrush="#A9B3C1" BorderThickness="2" CornerRadius="8" Background="White">
        <StackPanel VerticalAlignment="Center" HorizontalAlignment="Center">
          <TextBlock Text="Przeciągnij tu filmy lub cały folder" FontSize="20" FontWeight="SemiBold" HorizontalAlignment="Center"/>
          <TextBlock Text="Pliki zostają na Twoim dysku, a oryginały nie są zmieniane." Foreground="#5B6472" Margin="0,6,0,18" HorizontalAlignment="Center"/>
          <Button Name="Add" Content="Wybierz filmy" Padding="28,10" FontWeight="SemiBold" HorizontalAlignment="Center"/>
        </StackPanel>
      </Border>
      <ListView Name="List" BorderBrush="#D5DAE1" Visibility="Collapsed">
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
                <DockPanel>
                  <TextBlock Text="{Binding [Clock]}" DockPanel.Dock="Right" Foreground="#5B6472" Margin="8,0,0,0"/>
                  <TextBlock Text="{Binding [State_]}" TextWrapping="Wrap" ToolTip="{Binding [State_]}"/>
                </DockPanel>
                <ProgressBar Value="{Binding [Progress], Mode=OneWay}" IsIndeterminate="{Binding [Busy], Mode=OneWay}" Height="10" Margin="0,4,0,0" BorderThickness="0" Background="#E6E9EE" Foreground="#2F6FDE"/>
              </StackPanel>
            </DataTemplate></GridViewColumn.CellTemplate></GridViewColumn>
          </GridView>
        </ListView.View>
      </ListView>
    </Grid>
  </DockPanel>
</Window>
'@
$win = [Windows.Markup.XamlReader]::Load((New-Object Xml.XmlNodeReader $xaml))
$ui = @{}
foreach ($n in $xaml.SelectNodes('//*[@Name]').Name) { $ui[$n] = $win.FindName($n) }
$ui.List.ItemsSource = $S.Rows
$Labels = @{ 98 = 'Najlepsza'; 96 = 'Zalecana'; 93 = 'Mniejszy plik' }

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
        $r['SizeText'] = Format-Size $i.Size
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
        $r['SizeText'] = '{0} → {1} (−{2:N0}%)' -f (Format-Size $r['Size']), (Format-Size $new.Size), (100 - $r['After'])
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
        $line = 'zaznacz film na liście'
        if ($known.Count) {
            $now = ($known | ForEach-Object { $_['Size'] } | Measure-Object -Sum).Sum
            $then = ($known | ForEach-Object { ($_['Options'] | Where-Object Target -eq $t).Size } | Measure-Object -Sum).Sum
            $line = 'ok. {0} (−{1:N0}%)' -f (Format-Size $then), (100 - 100 * $then / $now)
        }
        $ui["Q$t"].Content = "$($Labels[$t]) · VMAF min. $t`n$line"
    }
    # Podsumowanie: zaznaczone i już gotowe w tej sesji.
    $count = @($known) + @($rows | Where-Object { $_['State'] -eq 'done' -and $_['Options'] })
    if ($count.Count) {
        $now = ($count | ForEach-Object { $_['Size'] } | Measure-Object -Sum).Sum
        $then = ($count | ForEach-Object { $_['Estimate'] } | Measure-Object -Sum).Sum
        $ui.Total.Text = 'Razem: {0} → ok. {1}, mniej o {2}' -f (Format-Size $now), (Format-Size $then), (Format-Size ($now - $then))
        $ui.TotalBar.Value = 100 * $then / $now
    }
    else { $ui.Total.Text = 'Nic nie jest zaznaczone do konwersji'; $ui.TotalBar.Value = 0 }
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
            $r['Options'] = $null; $r['State_'] = 'Czeka na analizę'; $r['After'] = [double]0; $r['Selected'] = $false; $r['State'] = 'new'
        }
    })
$ui.Go.Add_Click({ if ($S.Convert) { $S.Convert = $false; Stop-Work } else { $S.Convert = $true }; Update-View })

$timer = New-Object Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromMilliseconds(300)
$timer.Add_Tick({ Update-View })
$timer.Start()

$win.Add_Closing({
        if ($S.Convert -and [Windows.MessageBox]::Show($win, 'Trwa konwersja. Przerwać i zamknąć?', 'Video Converter', 'YesNo', 'Warning') -ne 'Yes') { $_.Cancel = $true; return }
        $S.Quit = $true; Stop-Work
    })

if ($Files) { Add-Files $Files }
[void]$win.ShowDialog()
$timer.Stop()
[void]$job.AsyncWaitHandle.WaitOne(5000)
