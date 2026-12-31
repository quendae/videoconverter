// Instalator i deinstalator w jednym pliku. Instaluje tylko dla bieżącego użytkownika, bez uprawnień administratora.
// Parametry: /uninstall odinstalowuje, /quiet nie pokazuje okien.
using System;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Windows.Forms;
using Microsoft.Win32;

static class Setup
{
    const string Name = "Qnd Video Converter";
    const string OldName = "Video Converter"; // nazwa do wersji 1.1.0; katalogi i klucz rejestru zostają, żeby aktualizacja działała
    const string Key = @"Software\Microsoft\Windows\CurrentVersion\Uninstall\VideoConverter";
    static readonly string Local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
    static readonly string Dir = Path.Combine(Local, @"Programs\VideoConverter");
    static readonly string Data = Path.Combine(Local, "VideoConverter"); // pobrany ffmpeg i pliki tymczasowe
    static readonly string Exe = Path.Combine(Dir, "Uninstall.exe");
    static readonly string PowerShell = Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe");
    static readonly string Run = "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File \"" + Path.Combine(Dir, "VideoConverter.ps1") + "\"";
    static readonly string[] Links = new[] { Environment.SpecialFolder.Programs, Environment.SpecialFolder.DesktopDirectory }
        .Select(f => Path.Combine(Environment.GetFolderPath(f), Name + ".lnk")).ToArray();
    static readonly string[] OldLinks = Links.Select(p => Path.Combine(Path.GetDirectoryName(p), OldName + ".lnk")).ToArray();
    static bool quiet;

    [STAThread]
    static int Main(string[] args)
    {
        Application.EnableVisualStyles();
        quiet = args.Contains("/quiet");
        try
        {
            if (Process.GetProcessesByName("powershell").Any(p => p.MainWindowTitle == Name || p.MainWindowTitle == OldName))
                throw new Exception("Program Qnd Video Converter jest otwarty. Zamknij go i spróbuj ponownie.");
            if (args.Contains("/uninstall")) Uninstall(); else Install();
            return 0;
        }
        catch (Exception e)
        {
            if (!quiet) MessageBox.Show(e.Message, "Instalator Qnd Video Converter", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
    }

    static bool Ask(string text)
    {
        return quiet || MessageBox.Show(text, "Instalator Qnd Video Converter", MessageBoxButtons.YesNo, MessageBoxIcon.Question) == DialogResult.Yes;
    }

    static void Install()
    {
        if (!Ask("Zainstalować Qnd Video Converter " + Application.ProductVersion + "?\n\nPowstanie skrót na pulpicie i w menu Start. Przy pierwszym uruchomieniu program pobierze ffmpeg.")) return;
        Directory.CreateDirectory(Dir);
        Assembly me = Assembly.GetExecutingAssembly();
        foreach (string name in me.GetManifestResourceNames())
            using (Stream from = me.GetManifestResourceStream(name))
            using (Stream to = File.Create(Path.Combine(Dir, name)))
                from.CopyTo(to);
        if (!string.Equals(me.Location, Exe, StringComparison.OrdinalIgnoreCase)) File.Copy(me.Location, Exe, true);

        foreach (string path in OldLinks) File.Delete(path);
        dynamic shell = Activator.CreateInstance(Type.GetTypeFromProgID("WScript.Shell"));
        foreach (string path in Links)
        {
            dynamic link = shell.CreateShortcut(path);
            link.TargetPath = PowerShell;
            link.Arguments = Run;
            link.WorkingDirectory = Dir;
            link.IconLocation = Path.Combine(Dir, "icon.ico");
            link.Description = "Zmniejsza filmy bez widocznej utraty jakości";
            link.WindowStyle = 7; // zminimalizowane: nie mignie okno konsoli
            link.Save();
        }

        using (RegistryKey k = Registry.CurrentUser.CreateSubKey(Key))
        {
            k.SetValue("DisplayName", Name);
            k.SetValue("DisplayVersion", Application.ProductVersion);
            k.SetValue("Publisher", "quendae");
            k.SetValue("DisplayIcon", Path.Combine(Dir, "icon.ico"));
            k.SetValue("InstallLocation", Dir);
            k.SetValue("UninstallString", "\"" + Exe + "\" /uninstall");
            k.SetValue("QuietUninstallString", "\"" + Exe + "\" /uninstall /quiet");
            k.SetValue("NoModify", 1);
            k.SetValue("NoRepair", 1);
        }
        if (!quiet && Ask("Gotowe. Uruchomić Qnd Video Converter teraz?"))
            Process.Start(new ProcessStartInfo(PowerShell, Run) { WindowStyle = ProcessWindowStyle.Hidden, WorkingDirectory = Dir });
    }

    static void Uninstall()
    {
        if (!Ask("Odinstalować Qnd Video Converter?\n\nTwoje filmy zostaną na swoim miejscu. Usunięty zostanie program i pobrany przez niego ffmpeg.")) return;
        if (Directory.Exists(Data)) Directory.Delete(Data, true);
        foreach (string path in Links.Concat(OldLinks)) File.Delete(path);
        foreach (string name in Assembly.GetExecutingAssembly().GetManifestResourceNames()) File.Delete(Path.Combine(Dir, name));
        Registry.CurrentUser.DeleteSubKeyTree(Key, false);
        if (!quiet) MessageBox.Show("Qnd Video Converter został odinstalowany.", "Instalator Qnd Video Converter", MessageBoxButtons.OK, MessageBoxIcon.Information);
        // Działający plik nie usunie sam siebie, więc robi to chwilę później cmd. Folder znika tylko, gdy jest pusty.
        Process.Start(new ProcessStartInfo("cmd.exe", "/c ping -n 3 127.0.0.1 >nul & del \"" + Exe + "\" & rd \"" + Dir + "\"")
        { WindowStyle = ProcessWindowStyle.Hidden, WorkingDirectory = Path.GetTempPath() });
    }
}
