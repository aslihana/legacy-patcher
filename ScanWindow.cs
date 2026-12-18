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

    internal ScanWindow()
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
        var catalog = (TextBlock)window.FindName("CatalogLabel");
        DateTime timestamp = ScanBundle.CatalogTimestamp;
        catalog.Text = "Bundled catalog  \u00b7  " + timestamp.ToString("d MMM yyyy", CultureInfo.CurrentCulture);
        if (timestamp < DateTime.UtcNow.AddDays(-45))
        {
            catalog.Text += " (over 45 days old)";
            catalog.ToolTip = "Rebuild with a current Microsoft catalog to check recent updates.";
        }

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

    private async void Scan(object sender, RoutedEventArgs args)
    {
        string selection = Selection();
        lastSelection = null;
        filters.IsEnabled = false;
        scanButton.IsEnabled = false;
        scanButton.Content = "Scanning...";
        results.ItemsSource = null;
        results.Visibility = Visibility.Collapsed;
        emptyMessage.Visibility = Visibility.Visible;
        emptyMessage.Text = "Waiting for scan results...";
        emptyMessage.ToolTip = null;
        status.Text = "Preparing the Microsoft catalog...";
        progressBar.Visibility = Visibility.Visible;
        progressBar.IsIndeterminate = true;
        try
        {
            var progress = new Progress<string>(message => status.Text = message);
            ScanReport report = await Task.Run(() => ReadReport(selection, progress));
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
            scanButton.Content = "Run offline scan";
            scanButton.IsEnabled = HasUpdateType();
        }
    }

    private static ScanReport ReadReport(string selection, IProgress<string> progress)
    {
        using (var bundle = new ScanBundle())
        {
            progress.Report("Checking the local server for missing updates...");
            ProcessStartInfo start = bundle.StartInfo(" -IncludeTypes " + selection + " -XmlReport -ResultPath \"" + bundle.ResultPath + "\"", false);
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
