using System.Text;

namespace PageMigrator.Configuration;

/// <summary>
/// Simple operator-facing prompts so teammates can run the tool without editing JSON.
/// Values entered here are used for the current run only and do not modify appsettings.json.
/// </summary>
public static class InteractiveRunConfigurator
{
    public static void Configure(SharePoint2016Settings sp2016Settings, SharePointOnlineSettings spoSettings, List<MigrationJobSettings> migrationJobs)
    {
        Console.WriteLine("Guided setup");
        Console.WriteLine("Press Enter to keep the current value shown in brackets.");
        Console.WriteLine("These answers are used for this run only. appsettings.json is not changed.");
        Console.WriteLine();

        /*
        var currentSourceSites = sp2016Settings.SiteUrls is { Count: > 0 }
            ? string.Join(", ", sp2016Settings.SiteUrls)
            : string.Empty;

        var sourceInput = ReadValue(
            "Source SharePoint 2016 site URL(s), separated by commas",
            currentSourceSites);

        var sourceSites = sourceInput
            .Split(',', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries)
            .Where(x => !string.IsNullOrWhiteSpace(x))
            .Distinct(StringComparer.OrdinalIgnoreCase)
            .ToList();

        while (sourceSites.Count == 0)
        {
            Console.WriteLine("At least one source site URL is required.");
            sourceInput = ReadValue("Source SharePoint 2016 site URL(s), separated by commas", currentSourceSites);
            sourceSites = sourceInput
                .Split(',', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries)
                .Where(x => !string.IsNullOrWhiteSpace(x))
                .Distinct(StringComparer.OrdinalIgnoreCase)
                .ToList();
        }

        sp2016Settings.SiteUrls = sourceSites;

        spoSettings.SiteUrl = ReadRequiredValue(
            "Destination SharePoint Online site URL",
            spoSettings.SiteUrl);

        */

        var existingJobs = migrationJobs.Count > 0
            ? migrationJobs.ToList()
            : new List<MigrationJobSettings>
            {
                new()
                {
                    Name = "Migration 1",
                    SourceSiteUrl = sp2016Settings.SiteUrls.FirstOrDefault() ?? string.Empty,
                    DestinationSiteUrl = spoSettings.SiteUrl
                }
            };

        var defaultJobCount = existingJobs.Count > 0 ? existingJobs.Count : 1;
        var jobCountText = ReadRequiredValue("How many migration site pairs do you want to run", defaultJobCount.ToString());

        if (!int.TryParse(jobCountText, out var jobCount) || jobCount <= 0)
        {
            Console.WriteLine("Invalid number of migration site pairs. Defaulting to 1.");
            jobCount = 1;
        }

        migrationJobs.Clear();

        Console.WriteLine();
        Console.WriteLine("Migration site pairs");

        for (var i = 0; i < jobCount; i++)
        {
            var existing = i < existingJobs.Count ? existingJobs[i] : new MigrationJobSettings();

            Console.WriteLine();
            Console.WriteLine("Site pair #{0}", i + 1);

            var job = new MigrationJobSettings
            {
                Name = ReadValue("Job name (optional)", existing.Name ?? $"Migration {i + 1}"),
                SourceSiteUrl = ReadRequiredValue("Source SharePoint 2016 site URL", existing.SourceSiteUrl),
                DestinationSiteUrl = ReadRequiredValue("Destination SharePoint Online site URL", existing.DestinationSiteUrl)
            };

            var savedPageFileNames = existing.SourcePageFileNames
                .Where(fileName => !string.IsNullOrWhiteSpace(fileName))
                .Select(fileName => fileName.Trim())
                .Distinct(StringComparer.OrdinalIgnoreCase)
                .ToList();

            var migrateSpecificPages = ReadYesNo(
                "Migrate only specific source page(s)",
                savedPageFileNames.Count > 0);

            if (migrateSpecificPages)
            {
                job.SourcePageFileNames = ReadPageFileNames(savedPageFileNames);

                job.ReplaceExistingDestinationPages = ReadYesNo(
                    "Replace matching destination page(s) before migration",
                    existing.ReplaceExistingDestinationPages);
            }
            else
            {
                job.SourcePageFileNames.Clear();
                job.ReplaceExistingDestinationPages = false;
            }


            migrationJobs.Add(job);
        }

        Console.WriteLine();
        Console.WriteLine("Source authentication");
        sp2016Settings.UseWindowsAuth = ReadYesNo(
            "Use your current Windows account for SharePoint 2016",
            sp2016Settings.UseWindowsAuth);

        if (!sp2016Settings.UseWindowsAuth)
        {
            sp2016Settings.UserName = ReadRequiredValue("Source user name", sp2016Settings.UserName);
            sp2016Settings.Domain = ReadValue("Source domain", sp2016Settings.Domain);
            sp2016Settings.Password = ReadSecret("Source password", sp2016Settings.Password);
        }
        else
        {
            Console.WriteLine("Using current Windows credentials for SharePoint 2016.");
        }

        Console.WriteLine();
        Console.WriteLine("Destination cleanup");
        spoSettings.DeleteExistingPagesBeforeMigration = ReadYesNo(
            "Delete existing destination pages before migration",
            spoSettings.DeleteExistingPagesBeforeMigration);

        Console.WriteLine();
        Console.WriteLine("SharePoint Online sign-in");
        Console.WriteLine("You do not need to enter a Microsoft 365 password here.");
        Console.WriteLine("A browser window will open during the run for interactive sign-in.");
        Console.WriteLine();

        Console.WriteLine("Run summary");
        Console.WriteLine("  Migration site pair(s): {0}", migrationJobs.Count);
        for (var i = 0; i < migrationJobs.Count; i++)
        {
            var job = migrationJobs[i];
            Console.WriteLine("    {0}. {1}", i + 1, string.IsNullOrWhiteSpace(job.Name) ? $"Migration {i + 1}" : job.Name);
            Console.WriteLine("       Source: {0}", job.SourceSiteUrl);
            Console.WriteLine("       Destination: {0}", job.DestinationSiteUrl);

            if (job.SourcePageFileNames.Count > 0)
            {
                Console.WriteLine("       Page filter ({0} file(s)):", job.SourcePageFileNames.Count);
                foreach (var fileName in job.SourcePageFileNames)
                    Console.WriteLine("         - {0}", fileName);
                Console.WriteLine("       Replace matching destination page(s): {0}", job.ReplaceExistingDestinationPages ? "Yes" : "No");
            }
            else
            {
                Console.WriteLine("       Page filter: All non-default pages");
            }

        }
        Console.WriteLine("  Source auth: {0}", sp2016Settings.UseWindowsAuth ? "Current Windows account" : "Configured user name and password");
        Console.WriteLine("  Destination cleanup: {0}", spoSettings.DeleteExistingPagesBeforeMigration ? "Enabled for each destination site" : "Disabled");
        Console.WriteLine();


        /*
        Console.WriteLine("Run summary");
        Console.WriteLine("  Source site(s): {0}", string.Join(", ", sp2016Settings.SiteUrls));
        Console.WriteLine("  Destination site: {0}", spoSettings.SiteUrl);
        Console.WriteLine("  Source auth: {0}", sp2016Settings.UseWindowsAuth ? "Current Windows account" : "Configured user name and password");
        Console.WriteLine("  Destination cleanup: {0}", spoSettings.DeleteExistingPagesBeforeMigration ? "Enabled" : "Disabled");
        Console.WriteLine();
        */

        if (!ReadYesNo("Continue with migration", true))
            throw new OperationCanceledException("Run cancelled by operator before migration started.");
    }

    private static List<string> ReadPageFileNames(List<string> savedFileNames)
    {
        Console.WriteLine("Enter one source page filename per line, including any commas in the filename.");
        Console.WriteLine("Press Enter on a blank line to finish.");
        if (savedFileNames.Count > 0)
        {
            Console.WriteLine("Press Enter at the first filename prompt to keep the saved page filter:");
            foreach (var fileName in savedFileNames)
                Console.WriteLine("  - {0}", fileName);
        }

        var fileNames = new List<string>();
        while (true)
        {
            Console.Write("Source page filename: ");
            var input = Console.ReadLine();
            if (input is null)
                throw new OperationCanceledException("Input ended while reading the source page filter.");

            if (!string.IsNullOrWhiteSpace(input))
            {
                fileNames.Add(input.Trim());
                continue;
            }

            if (fileNames.Count > 0)
                return fileNames.Distinct(StringComparer.OrdinalIgnoreCase).ToList();

            if (savedFileNames.Count > 0)
                return savedFileNames;

            Console.WriteLine("Enter at least one source page filename.");
        }
    }

    private static string ReadRequiredValue(string label, string? currentValue)
    {
        while (true)
        {
            var value = ReadValue(label, currentValue);
            if (!string.IsNullOrWhiteSpace(value))
                return value;

            Console.WriteLine("This value is required.");
        }
    }

    private static string ReadValue(string label, string? currentValue)
    {
        var display = string.IsNullOrWhiteSpace(currentValue) ? "" : $" [{currentValue}]";
        Console.Write("{0}{1}: ", label, display);
        var input = Console.ReadLine();

        return string.IsNullOrWhiteSpace(input)
            ? currentValue?.Trim() ?? string.Empty
            : input.Trim();
    }

    private static bool ReadYesNo(string label, bool currentValue)
    {
        var display = currentValue ? "Y" : "N";

        while (true)
        {
            Console.Write("{0} [Y/N] [{1}]: ", label, display);
            var input = Console.ReadLine();

            if (string.IsNullOrWhiteSpace(input))
                return currentValue;

            input = input.Trim();
            if (input.Equals("y", StringComparison.OrdinalIgnoreCase) ||
                input.Equals("yes", StringComparison.OrdinalIgnoreCase))
            {
                return true;
            }

            if (input.Equals("n", StringComparison.OrdinalIgnoreCase) ||
                input.Equals("no", StringComparison.OrdinalIgnoreCase))
            {
                return false;
            }

            Console.WriteLine("Please answer Y or N.");
        }
    }

    private static string? ReadSecret(string label, string? currentValue)
    {
        var hasCurrentValue = !string.IsNullOrEmpty(currentValue);
        Console.Write("{0}{1}: ", label, hasCurrentValue ? " [press Enter to keep current saved value]" : "");

        var builder = new StringBuilder();
        while (true)
        {
            var key = Console.ReadKey(intercept: true);

            if (key.Key == ConsoleKey.Enter)
            {
                Console.WriteLine();
                if (builder.Length == 0)
                    return currentValue;

                return builder.ToString();
            }

            if (key.Key == ConsoleKey.Backspace)
            {
                if (builder.Length > 0)
                {
                    builder.Length--;
                    Console.Write("\b \b");
                }
                continue;
            }

            if (!char.IsControl(key.KeyChar))
            {
                builder.Append(key.KeyChar);
                Console.Write("*");
            }
        }
    }
}
