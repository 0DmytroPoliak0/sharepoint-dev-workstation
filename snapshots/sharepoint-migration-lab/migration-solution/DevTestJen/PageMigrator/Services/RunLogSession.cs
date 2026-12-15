using System.Text;

namespace PageMigrator.Services;

/// <summary>
/// Mirrors console output into a timestamped log file so non-technical operators
/// can save and share one file after a run.
/// </summary>
public sealed class RunLogSession : IDisposable
{
    private readonly TextWriter _originalOut;
    private readonly TextWriter _originalError;
    private readonly StreamWriter _logWriter;
    private bool _disposed;
    private int _warningCount;
    private int _failureCount;

    public string LogPath { get; }
    public int WarningCount => _warningCount;
    public int FailureCount => _failureCount;

    private RunLogSession(string logPath, StreamWriter logWriter)
    {
        LogPath = logPath;
        _logWriter = logWriter;
        _originalOut = Console.Out;
        _originalError = Console.Error;

        Console.SetOut(new TeeTextWriter(_originalOut, _logWriter, this));
        Console.SetError(new TeeTextWriter(_originalError, _logWriter, this));
    }

    public static RunLogSession Start(string baseDirectory)
    {
        var logsDirectory = Path.Combine(baseDirectory, "Logs");
        Directory.CreateDirectory(logsDirectory);

        var logPath = Path.Combine(
            logsDirectory,
            $"PageMigrator-run-{DateTime.Now:yyyyMMdd-HHmmss}.log");

        var logWriter = new StreamWriter(logPath, append: false, Encoding.UTF8)
        {
            AutoFlush = true
        };

        return new RunLogSession(logPath, logWriter);
    }

    public void Dispose()
    {
        if (_disposed)
            return;

        Console.SetOut(_originalOut);
        Console.SetError(_originalError);
        _logWriter.Dispose();
        _disposed = true;
    }

    private void InspectLine(string? line)
    {
        if (string.IsNullOrWhiteSpace(line))
            return;

        var trimmed = line.Trim();

        if (trimmed.Contains("Warning:", StringComparison.OrdinalIgnoreCase))
            _warningCount++;

        if (trimmed.StartsWith("Failed", StringComparison.OrdinalIgnoreCase) ||
            trimmed.Contains(" Failed:", StringComparison.OrdinalIgnoreCase) ||
            trimmed.Contains(" failed ", StringComparison.OrdinalIgnoreCase) ||
            trimmed.Contains(" failed:", StringComparison.OrdinalIgnoreCase))
        {
            _failureCount++;
        }
    }

    private sealed class TeeTextWriter : TextWriter
    {
        private readonly TextWriter _left;
        private readonly TextWriter _right;
        private readonly RunLogSession _owner;

        public TeeTextWriter(TextWriter left, TextWriter right, RunLogSession owner)
        {
            _left = left;
            _right = right;
            _owner = owner;
        }

        public override Encoding Encoding => _left.Encoding;

        public override void Write(char value)
        {
            _left.Write(value);
            _right.Write(value);
        }

        public override void Write(string? value)
        {
            _left.Write(value);
            _right.Write(value);
        }

        public override void WriteLine(string? value)
        {
            _left.WriteLine(value);
            _right.WriteLine(value);
            _owner.InspectLine(value);
        }

        public override void Flush()
        {
            _left.Flush();
            _right.Flush();
        }
    }
}
