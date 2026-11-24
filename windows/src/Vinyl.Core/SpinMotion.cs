namespace Vinyl.Core;

/// What SpinMotion drives: the platform's record layer.
public interface ISpinOutput
{
    /// Monotonic time in seconds.
    double Now { get; }
    /// Angle in radians, counter-clockwise positive (Core Animation convention).
    void SetAngle(double angle);
    /// Hand off to an endless compositor animation: from `angle`, decreasing by 2π every 2π/omega s.
    void StartSteady(double angle, double omega);
    void StopSteady();
    /// Per-frame callbacks (Tick) while ramping.
    void StartTicks();
    void StopTicks();
}

/// Drives the disc rotation like a real platter: eases up to 33⅓ rpm on play, coasts down on
/// pause. While ramping it ticks per frame; at steady speed it hands off to an endless animation
/// so the app does no per-frame work. A line-for-line port of the Mac app's SpinController.
public sealed class SpinMotion
{
    public const double Rpm = 100.0 / 3.0;
    public static readonly double Omega = 2 * Math.PI * Rpm / 60;    // rad/s
    public const double SpinUp = 0.8;
    public const double SpinDown = 1.2;

    private readonly ISpinOutput output;

    /// Records turn clockwise, so velocity is negative while playing.
    private double angle;
    private double velocity;
    private (double from, double to, double start, double duration)? ramp;
    private (double angle, double time)? steadyStart;
    private double lastTick;
    private int tickCount;
    private bool ticking;

    public bool IsSpinning { get; private set; }
    /// Screen asleep/locked or the desktop is covered: freeze in place, no work at all.
    public bool IsSuspended { get; private set; }
    public double Angle => angle;

    public SpinMotion(ISpinOutput output) { this.output = output; }

    public void SetSuspended(bool s)
    {
        if (s == IsSuspended) return;
        IsSuspended = s;
        double now = output.Now;
        if (s)
        {
            LeaveSteady(now);
            ramp = null;
            StopTicks();
            velocity = 0;
            Log.Trace("suspended");
        }
        else
        {
            Log.Trace("resumed");
            if (IsSpinning)
            {
                velocity = -Omega;
                StartSteady(now);
            }
        }
    }

    public void SetSpinning(bool on, bool animated = true)
    {
        if (on == IsSpinning && animated) return;
        IsSpinning = on;
        if (IsSuspended) return;          // applied on resume
        double now = output.Now;
        double target = on ? -Omega : 0;

        LeaveSteady(now);

        if (!animated)
        {
            ramp = null;
            velocity = target;
            StopTicks();
            if (on) StartSteady(now);
            return;
        }
        if (velocity == target)
        {
            if (on) StartSteady(now);
            return;
        }
        ramp = (velocity, target, now, on ? SpinUp : SpinDown);
        Log.Trace($"ramp start -> {(on ? "on" : "off")}");
        lastTick = now;
        tickCount = 0;
        StartTicks();
    }

    /// Leave the free-running animation; continue from where it visually is.
    private void LeaveSteady(double now)
    {
        if (steadyStart is not { } s) return;
        angle = s.angle - Omega * (now - s.time);
        angle %= 2 * Math.PI;
        output.StopSteady();
        steadyStart = null;
        velocity = -Omega;
        output.SetAngle(angle);
    }

    private void StartSteady(double now)
    {
        output.SetAngle(angle);
        output.StartSteady(angle, Omega);
        Log.Trace("steady spin (animation handoff)");
        steadyStart = (angle, now);
    }

    private void StartTicks()
    {
        if (!ticking) { ticking = true; output.StartTicks(); }
    }

    private void StopTicks()
    {
        if (ticking) { Log.Trace("frame ticks paused"); ticking = false; output.StopTicks(); }
    }

    public void Tick()
    {
        if (ramp is not { } r) { StopTicks(); return; }
        double now = output.Now;
        double dt = Math.Min(0.1, Math.Max(0, now - lastTick));
        lastTick = now;
        tickCount++;
        double p = Math.Min(1, (now - r.start) / r.duration);
        double e = p * p * (3 - 2 * p);                       // smoothstep
        double v = r.from + (r.to - r.from) * e;
        angle += 0.5 * (velocity + v) * dt;
        angle %= 2 * Math.PI;
        velocity = v;
        output.SetAngle(angle);
        if (p >= 1)
        {
            Log.Trace($"ramp end after {now - r.start:F2}s, {tickCount} frames");
            ramp = null;
            velocity = r.to;
            StopTicks();
            if (r.to != 0) StartSteady(now);
        }
    }

    public void Invalidate()
    {
        StopTicks();
        output.StopSteady();
        steadyStart = null;
    }
}
