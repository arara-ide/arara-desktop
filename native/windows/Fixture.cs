using System.Drawing;
using System.Windows.Forms;

internal static class Fixture
{
    private static void Record(string kind) { Console.WriteLine($"{kind}:{DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() / 1000.0:R}"); Console.Out.Flush(); }
    public static void Run()
    {
        if (!Environment.GetCommandLineArgs().Contains("--fixture-standard") && FixtureToken.LaunchStandard()) return;
        using var form = new Form { Text = "Arara Desktop Fixture", ClientSize = new Size(420, 420), StartPosition = FormStartPosition.Manual, Location = new Point(80, 80), KeyPreview = true };
        var text = new TextBox { AccessibleName = "Fixture input", Text = "Initial", Location = new Point(20, 25), Width = 350 };
        var button = new Button { AccessibleName = "Apply fixture", Text = "Apply fixture", Location = new Point(20, 70), Width = 180 };
        var result = new Label { Text = "Waiting", Location = new Point(20, 110), Width = 350 };
        var password = new TextBox { AccessibleName = "Fixture protected", Text = "fixture-secret", UseSystemPasswordChar = true, Location = new Point(220, 70), Width = 160 };
        var canvas = new Panel { Location = new Point(0, 200), Size = new Size(420, 220), BackColor = Color.CornflowerBlue, TabStop = true };
        canvas.MouseDown += (_, _) => { canvas.Focus(); Record("mouse_down"); };
        canvas.MouseUp += (_, _) => Record("mouse_up");
        form.KeyDown += (_, _) => Record("key_down");
        form.KeyUp += (_, _) => Record("key_up");
        var delayed = new Button { Text = "Delayed fixture", Location = new Point(20, 150), Width = 180, Enabled = false };
        using var timer = new System.Windows.Forms.Timer { Interval = 250 };
        timer.Tick += (_, _) => { timer.Stop(); delayed.Enabled = true; };
        button.Click += (_, _) =>
        {
            result.Text = $"Applied: {text.Text}";
            delayed.Enabled = false;
            timer.Stop();
            timer.Start();
        };
        delayed.Click += (_, _) => result.Text = "Batch completed";
        form.Controls.AddRange([text, button, result, password, canvas, delayed]);
        form.Shown += (_, _) => { form.Activate(); Record("fixture_ready"); };
        System.Windows.Forms.Application.Run(form);
    }
}
