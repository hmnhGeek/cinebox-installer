// CineBox-Setup.exe: a single-file, self-extracting installer.
//
// The CineBox app zip and the setup wizard (setup.ps1) are embedded as
// resources. This stub unpacks them to a private temporary folder, runs the
// wizard, waits for it, and cleans up. Command-line arguments are passed to
// the wizard unchanged, so "CineBox-Setup.exe -Silent -NoLaunch" works.
//
// Compiled by make-installer.ps1 with the C# compiler that ships with
// Windows; no extra tools are needed.
using System;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Reflection;
using System.Windows.Forms;

internal static class SetupStub
{
    private static readonly string[] Payload = { "setup.ps1", "version.txt", "CineBox.zip", "cinebox.ico", "sidebar.png", "mark.png", "wordmark.png" };

    [STAThread]
    private static int Main(string[] args)
    {
        string dir = Path.Combine(Path.GetTempPath(),
            "CineBoxSetup-" + Guid.NewGuid().ToString("N").Substring(0, 8));
        Form splash = null;

        try
        {
            bool silent = Array.Exists(args,
                a => string.Equals(a, "-Silent", StringComparison.OrdinalIgnoreCase));

            if (!silent) splash = ShowSplash();

            Directory.CreateDirectory(dir);
            Assembly assembly = Assembly.GetExecutingAssembly();

            foreach (string name in Payload)
            {
                using (Stream input = assembly.GetManifestResourceStream(name))
                {
                    if (input == null)
                        throw new InvalidOperationException("The installer is damaged (missing " + name + ").");

                    using (FileStream output = File.Create(Path.Combine(dir, name)))
                        input.CopyTo(output);
                }
                Application.DoEvents();
            }

            string script = Path.Combine(dir, "setup.ps1");
            ProcessStartInfo start = new ProcessStartInfo("powershell.exe",
                "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File \"" + script + "\" " + JoinArgs(args))
            {
                UseShellExecute = false,
                CreateNoWindow = true,
                WorkingDirectory = dir
            };

            if (splash != null) { splash.Close(); splash = null; }

            using (Process wizard = Process.Start(start))
            {
                wizard.WaitForExit();
                return wizard.ExitCode;
            }
        }
        catch (Exception error)
        {
            if (splash != null) splash.Close();
            MessageBox.Show("CineBox Setup could not start.\n\n" + error.Message,
                "CineBox Setup", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
        finally
        {
            try { Directory.Delete(dir, true); } catch { /* leftovers in %TEMP% are harmless */ }
        }
    }

    private static string JoinArgs(string[] args)
    {
        string[] quoted = new string[args.Length];
        for (int i = 0; i < args.Length; i++) quoted[i] = Quote(args[i]);
        return string.Join(" ", quoted);
    }

    private static string Quote(string arg)
    {
        if (arg.Length > 0 && arg.IndexOfAny(new[] { ' ', '\t', '"' }) < 0) return arg;
        return "\"" + arg.Replace("\\\"", "\\\\\"").Replace("\"", "\\\"") + "\"";
    }

    // A small dark "preparing" window (CineBox mark + wordmark) while ~100 MB is unpacked.
    private static Form ShowSplash()
    {
        Image mark = LoadImage("mark.png");
        Image wordmark = LoadImage("wordmark.png");
        Color gold = Color.FromArgb(0xC4, 0xA6, 0x6A);

        Form form = new Form
        {
            FormBorderStyle = FormBorderStyle.None,
            StartPosition = FormStartPosition.CenterScreen,
            BackColor = Color.FromArgb(0x0E, 0x0E, 0x0D),
            Size = new Size(380, 230),
            TopMost = true,
            ShowInTaskbar = false
        };
        form.Paint += (s, e) =>
        {
            e.Graphics.InterpolationMode = System.Drawing.Drawing2D.InterpolationMode.HighQualityBicubic;
            using (Pen pen = new Pen(gold)) e.Graphics.DrawRectangle(pen, 0, 0, form.Width - 1, form.Height - 1);
            if (mark != null) e.Graphics.DrawImage(mark, (form.Width - 76) / 2, 26, 76, 76);
            if (wordmark != null)
                e.Graphics.DrawImage(wordmark, (form.Width - 170) / 2, 112, 170, (int)(170f * wordmark.Height / wordmark.Width));
            using (Font font = new Font("Segoe UI", 10))
            using (Brush brush = new SolidBrush(Color.FromArgb(0xA5, 0xA1, 0x97)))
            {
                StringFormat centre = new StringFormat { Alignment = StringAlignment.Center };
                e.Graphics.DrawString("Preparing setup...", font, brush, new RectangleF(0, 182, form.Width, 24), centre);
            }
        };

        form.Show();
        form.Refresh();
        return form;
    }

    private static Image LoadImage(string name)
    {
        try
        {
            using (Stream input = Assembly.GetExecutingAssembly().GetManifestResourceStream(name))
            {
                if (input == null) return null;
                using (Image raw = Image.FromStream(input)) return new Bitmap(raw);
            }
        }
        catch { return null; }
    }
}
