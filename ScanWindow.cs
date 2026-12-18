using System;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Markup;
using System.Xml.Linq;
using Microsoft.Win32;

internal sealed class ScanWindow
{
    private readonly Window window;
    private readonly StackPanel filters;
    private readonly CheckBox[] choices;
    private readonly Button scanButton;
    private readonly ProgressBar progressBar;
    private readonly DataGrid results;
    private readonly TextBlock status;
    private readonly TextBlock emptyMessage;
    private readonly TextBlock serverLabel;
    private readonly StackPanel catalogControls;
    private readonly Button bundledButton;
    private readonly TextBlock catalogLabel;
    private readonly TextBox catalogPathLabel;
    private readonly TextBlock catalogDate;
    private string externalCatalog;
    private string lastSelection;
    private string lastSummary;

    [STAThread]
    private static void Main()
    {
        var app = new Application();
        try
        {
            app.Run(new ScanWindow().window);
        }
        catch (Exception error)
        {
            MessageBox.Show(error.Message, "Legacy Patcher", MessageBoxButton.OK, MessageBoxImage.Error);
        }
    }

    internal ScanWindow() : this(PickCatalog)
    {
    }

    internal ScanWindow(Func<Window, string> pickCatalog)
    {
        using (Stream layout = ScanBundle.Assembly.GetManifestResourceStream("ScanWindow.xaml"))
        {
            window = (Window)XamlReader.Load(layout);
        }

        filters = (StackPanel)window.FindName("Filters");
        choices = filters.Children.OfType<CheckBox>().ToArray();
        scanButton = (Button)window.FindName("ScanButton");
        progressBar = (ProgressBar)window.FindName("ScanProgress");
        results = (DataGrid)window.FindName("Results");
        status = (TextBlock)window.FindName("Status");
        emptyMessage = (TextBlock)window.FindName("EmptyMessage");
        serverLabel = (TextBlock)window.FindName("ServerLabel");
        catalogControls = (StackPanel)window.FindName("CatalogControls");
        bundledButton = (Button)window.FindName("BundledCatalog");
        catalogLabel = (TextBlock)window.FindName("CatalogLabel");
        catalogPathLabel = (TextBox)window.FindName("CatalogPath");
        catalogDate = (TextBlock)window.FindName("CatalogDate");
        UpdateCatalogDisplay();

        ((Button)window.FindName("ChooseCatalog")).Click += (sender, args) =>
        {
            string path = pickCatalog(window);
            if (!string.IsNullOrEmpty(path)) ChangeCatalog(path);
        };
        bundledButton.Click += (sender, args) => ChangeCatalog(null);

        foreach (CheckBox choice in choices)
        {
            choice.Checked += SelectionChanged;
            choice.Unchecked += SelectionChanged;
        }
        scanButton.Click += Scan;
        window.Closing += (sender, args) =>
        {
            if (progressBar.IsIndeterminate)
            {
                args.Cancel = true;
                status.Text = "The scan is still running. You can close this window when it finishes.";
            }
        };
    }

    private static string PickCatalog(Window owner)
    {
        var picker = new OpenFileDialog
        {
            Title = "Choose a local Microsoft offline catalog",
            Filter = "CAB files (*.cab)|*.cab",
            CheckFileExists = true
        };
        return picker.ShowDialog(owner) == true ? picker.FileName : null;
    }

    private void ChangeCatalog(string path)
    {
        if (progressBar.IsIndeterminate || string.Equals(externalCatalog, path, StringComparison.Ordinal)) return;

        externalCatalog = path;
        lastSelection = null;
        UpdateCatalogDisplay();
        ClearResults("Run a scan to see matching KBs here.");
        status.Text = "Ready to scan.";
    }

    private void UpdateCatalogDisplay()
    {
        bool bundled = externalCatalog == null;
        bundledButton.IsEnabled = !bundled;
        catalogLabel.Text = bundled ? "Bundled catalog" : "External catalog";
        catalogPathLabel.Visibility = bundled ? Visibility.Collapsed : Visibility.Visible;
        catalogPathLabel.Text = externalCatalog ?? "";
        DateTime? modified = bundled ? ScanBundle.CatalogTimestamp : ReadModifiedDate(externalCatalog);
        catalogDate.Text = "File modified date: " + (modified.HasValue
            ? modified.Value.ToString("d MMM yyyy", CultureInfo.CurrentCulture) + " UTC"
            : "unavailable");
    }

    private static DateTime? ReadModifiedDate(string path)
    {
        try
        {
            if (!IsLocalPath(path)) return null;
            var file = new FileInfo(path);
            return file.Exists ? (DateTime?)file.LastWriteTimeUtc : null;
        }
        catch (IOException) { return null; }
        catch (UnauthorizedAccessException) { return null; }
    }

    private static bool IsLocalPath(string path)
    {
        string root = Path.GetPathRoot(path);
        return !string.IsNullOrEmpty(root) && root.Length == 3 && root[1] == ':' &&
            new DriveInfo(root).DriveType != DriveType.Network;
    }

    private string Selection()
    {
        // The checkbox order matches the scanner's numbered update types.
        return string.Join(",", Enumerable.Range(0, choices.Length)
            .Where(index => choices[index].IsChecked == true).Select(index => index + 1));
    }

    private bool HasUpdateType()
    {
        return choices.Take(4).Any(choice => choice.IsChecked == true);
    }

    private void SelectionChanged(object sender, RoutedEventArgs args)
    {
        scanButton.IsEnabled = HasUpdateType();
        if (lastSelection != null)
        {
            status.Text = Selection() == lastSelection ? lastSummary : "Filters changed. Run a new scan to refresh the results.";
        }
    }

    private void ClearResults(string message)
    {
        results.ItemsSource = null;
        results.Visibility = Visibility.Collapsed;
        emptyMessage.Visibility = Visibility.Visible;
        emptyMessage.Text = message;
        emptyMessage.ToolTip = null;
    }

    private async void Scan(object sender, RoutedEventArgs args)
    {
        string selection = Selection();
        string catalogPath = externalCatalog;
        lastSelection = null;
        filters.IsEnabled = false;
        catalogControls.IsEnabled = false;
        scanButton.IsEnabled = false;
        scanButton.Content = "Scanning...";
        ClearResults("Waiting for scan results...");
        UpdateCatalogDisplay();
        status.Text = catalogPath == null ? "Preparing the bundled catalog..." : "Verifying the selected Microsoft catalog...";
        progressBar.Visibility = Visibility.Visible;
        progressBar.IsIndeterminate = true;
        try
        {
            var progress = new Progress<string>(message => status.Text = message);
            ScanReport report = await Task.Run(() => ReadReport(selection, catalogPath, progress));
            serverLabel.Text = report.ServerName;
            int count = report.Updates.Length;
            lastSummary = string.Format(CultureInfo.CurrentCulture, "{0:N0} of {1:N0} missing updates match these filters.", count, report.TotalMissing);
            lastSelection = selection;
            status.Text = lastSummary;
            if (count == 0)
            {
                emptyMessage.Text = "No updates in this catalog match the selected filters.";
            }
            else
            {
                emptyMessage.Visibility = Visibility.Collapsed;
                results.ItemsSource = report.Updates;
                results.Visibility = Visibility.Visible;
            }
        }
        catch (Exception error)
        {
            status.Text = "Scan failed.";
            emptyMessage.Text = error.Message.Split(new[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries).FirstOrDefault()
                ?? "Windows Update Agent could not complete the scan.";
            emptyMessage.ToolTip = error.Message;
        }
        finally
        {
            progressBar.IsIndeterminate = false;
            progressBar.Visibility = Visibility.Collapsed;
            filters.IsEnabled = true;
            catalogControls.IsEnabled = true;
            scanButton.Content = "Run offline scan";
            scanButton.IsEnabled = HasUpdateType();
        }
    }

    private static FileStream OpenExternalCatalog(string path)
    {
        if (!IsLocalPath(path) || !string.Equals(Path.GetExtension(path), ".cab", StringComparison.OrdinalIgnoreCase))
        {
            throw new InvalidDataException("Choose a local Microsoft offline catalog (.cab file).");
        }

        try
        {
            // Prevent writes or replacement while the signature and scan use this path.
            return new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read);
        }
        catch (IOException error)
        {
            throw new IOException("The selected CAB could not be read. " + error.Message, error);
        }
        catch (UnauthorizedAccessException error)
        {
            throw new IOException("The selected CAB could not be read. " + error.Message, error);
        }
    }

    private static ScanReport ReadReport(string selection, string catalogPath, IProgress<string> progress)
    {
        using (var externalFile = catalogPath == null ? null : OpenExternalCatalog(catalogPath))
        {
            if (externalFile != null) CatalogSignature.RequireTrustedMicrosoftSignature(externalFile);
            return RunScanner(selection, catalogPath, progress);
        }
    }

    private static ScanReport RunScanner(string selection, string catalogPath, IProgress<string> progress)
    {
        using (var bundle = new ScanBundle(catalogPath == null))
        {
            progress.Report("Checking the local server for missing updates...");
            string arguments = " -IncludeTypes " + selection + " -XmlReport -ResultPath \"" + bundle.ResultPath + "\"";
            if (catalogPath != null) arguments += " -CabPath \"" + catalogPath + "\"";
            ProcessStartInfo start = bundle.StartInfo(arguments, false);
            start.RedirectStandardOutput = true;
            using (Process scanner = Process.Start(start))
            {
                scanner.BeginOutputReadLine();
                string errors = scanner.StandardError.ReadToEnd();
                scanner.WaitForExit();
                if (scanner.ExitCode != 0)
                {
                    throw new InvalidOperationException(string.IsNullOrWhiteSpace(errors)
                        ? "The scanner exited with code " + scanner.ExitCode + "." : errors.Trim());
                }
            }

            XElement report = XDocument.Load(bundle.ResultPath).Root;
            return new ScanReport
            {
                ServerName = (string)report.Element("ServerName"),
                TotalMissing = (int)report.Element("TotalMissing"),
                Updates = report.Element("Updates").Elements("MissingUpdate").Select(update => new MissingUpdate
                {
                    Number = (int)update.Element("Number"),
                    KB = (string)update.Element("KB"),
                    Title = (string)update.Element("Title")
                }).ToArray()
            };
        }
    }
}

internal sealed class ScanReport
{
    public string ServerName { get; set; }
    public int TotalMissing { get; set; }
    public MissingUpdate[] Updates { get; set; }
}

internal sealed class MissingUpdate
{
    public int Number { get; set; }
    public string KB { get; set; }
    public string Title { get; set; }
}
