using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading.Tasks;

/// <summary>Beats, hits per frequency band and loudness of one audio file. All times are in seconds.</summary>
public sealed class AudioAnalysis
{
    public const int BandCount = 4;
    private const int WindowSize = 1024;
    private const int HopSize = 512;
    private const double LogGain = 1000;
    private const double MinHitGap = 0.1;
    private const double ThresholdWindow = 0.5;
    private const double MinBpm = 60;
    private const double MaxBpm = 190;
    private const double PreferredBpm = 120;
    private const double TempoTightness = 100;
    private const double SilenceLevel = 0.001;
    // Beats are mostly carried by the bass.
    private static readonly double[] BeatWeights = { 4, 1, 1, 1 };
    // Upper limits in Hz: bass, low mids, high mids. Treble is everything above.
    private static readonly double[] BandLimits = { 150, 800, 4000 };

    private readonly List<double>[] energies = new List<double>[BandCount];
    private readonly List<double> volumes = new List<double>();
    private readonly double[] window = new double[WindowSize];
    private double[] levels;
    private int filled;
    private int sampleRate;

    public double[] Beats { get; private set; }
    public double[][] BandHits { get; private set; }
    public double Bpm { get; private set; }
    public double Duration { get; private set; }

    private double FrameRate { get { return (double)sampleRate / HopSize; } }

    private AudioAnalysis()
    {
        for (int b = 0; b < BandCount; b++) { energies[b] = new List<double>(); }
    }

    public static Task<AudioAnalysis> AnalyzeAsync(string path)
    {
        return Task.Run(() => Analyze(path));
    }

    public static AudioAnalysis Analyze(string path)
    {
        AudioAnalysis analysis = new AudioAnalysis();
        AudioDecoder.Decode(path, rate => analysis.sampleRate = rate, analysis.AddSample);
        if (analysis.volumes.Count == 0) { throw new InvalidOperationException("The file holds no usable audio."); }
        analysis.Finish();
        return analysis;
    }

    /// <summary>Number of times at or before <paramref name="time"/>.</summary>
    public static int CountUntil(double[] times, double time)
    {
        int index = Array.BinarySearch(times, time);
        return index >= 0 ? index + 1 : ~index;
    }

    /// <summary>Loudness from 0 to 1, relative to the loud parts of the file.</summary>
    public double LevelAt(double time)
    {
        int frame = (int)(time * FrameRate);
        return frame < 0 || frame >= levels.Length ? 0 : levels[frame];
    }

    private void AddSample(float sample)
    {
        window[filled++] = sample;
        if (filled < WindowSize) { return; }
        MeasureWindow();
        Array.Copy(window, HopSize, window, 0, WindowSize - HopSize);
        filled = WindowSize - HopSize;
    }

    private void MeasureWindow()
    {
        double[] real = new double[WindowSize];
        double[] imaginary = new double[WindowSize];
        double sum = 0;
        for (int i = 0; i < WindowSize; i++)
        {
            sum += window[i] * window[i];
            real[i] = window[i] * (0.5 - 0.5 * Math.Cos(2 * Math.PI * i / WindowSize));
        }
        volumes.Add(Math.Sqrt(sum / WindowSize));
        Transform(real, imaginary);
        double[] bands = new double[BandCount];
        for (int i = 1; i < WindowSize / 2; i++)
        {
            double frequency = (double)i * sampleRate / WindowSize;
            bands[BandLimits.Count(limit => frequency >= limit)] += real[i] * real[i] + imaginary[i] * imaginary[i];
        }
        for (int b = 0; b < BandCount; b++) { energies[b].Add(bands[b]); }
    }

    // In-place radix-2 FFT of a real signal (imaginary starts at zero).
    private static void Transform(double[] real, double[] imaginary)
    {
        int n = real.Length;
        for (int i = 1, j = 0; i < n; i++)
        {
            int bit = n >> 1;
            for (; (j & bit) != 0; bit >>= 1) { j ^= bit; }
            j ^= bit;
            if (i < j) { double swap = real[i]; real[i] = real[j]; real[j] = swap; }
        }
        for (int size = 2; size <= n; size <<= 1)
        {
            for (int k = 0; k < size / 2; k++)
            {
                double angle = -2 * Math.PI * k / size, cos = Math.Cos(angle), sin = Math.Sin(angle);
                for (int a = k; a < n; a += size)
                {
                    int b = a + size / 2;
                    double re = real[b] * cos - imaginary[b] * sin, im = real[b] * sin + imaginary[b] * cos;
                    real[b] = real[a] - re; imaginary[b] = imaginary[a] - im;
                    real[a] += re; imaginary[a] += im;
                }
            }
        }
    }

    private void Finish()
    {
        Duration = (double)(volumes.Count * HopSize + WindowSize - HopSize) / sampleRate;
        levels = NormalizeLevels();
        Beats = new double[0];
        BandHits = Enumerable.Range(0, BandCount).Select(b => new double[0]).ToArray();
        if (volumes.Max() < SilenceLevel) { return; }
        double[][] rises = energies.Select(MeasureRises).ToArray();
        BandHits = rises.Select(FindHits).ToArray();
        double[] onsets = Enumerable.Range(0, volumes.Count).Select(t => rises.Select((r, b) => r[t] * BeatWeights[b]).Sum()).ToArray();
        if (onsets.Max() > 0) { Beats = TrackBeats(onsets); }
    }

    private double[] NormalizeLevels()
    {
        double loud = Math.Max(volumes.OrderBy(v => v).ElementAt((int)(volumes.Count * 0.95)), SilenceLevel);
        return volumes.Select(v => Math.Min(v / loud, 1)).ToArray();
    }

    private static double[] MeasureRises(List<double> energy)
    {
        double max = Math.Max(energy.Max(), 1e-9);
        double[] logs = energy.Select(e => Math.Log(1 + LogGain * e / max)).ToArray();
        return logs.Select((value, t) => t == 0 ? 0 : Math.Max(0, value - logs[t - 1])).ToArray();
    }

    private double TimeOf(int frame)
    {
        return (frame * (double)HopSize + WindowSize / 2) / sampleRate;
    }

    private double[] FindHits(double[] rises)
    {
        int reach = (int)(ThresholdWindow * FrameRate);
        double floor = rises.Max() * 0.15;
        List<double> hits = new List<double>();
        for (int t = 1; t < rises.Length - 1; t++)
        {
            if (rises[t] <= floor || rises[t] < rises[t - 1] || rises[t] < rises[t + 1]) { continue; }
            int from = Math.Max(0, t - reach), to = Math.Min(rises.Length, t + reach);
            double mean = 0;
            for (int i = from; i < to; i++) { mean += rises[i] / (to - from); }
            bool farEnough = hits.Count == 0 || TimeOf(t) - hits[hits.Count - 1] >= MinHitGap;
            if (rises[t] > mean * 2 && farEnough) { hits.Add(TimeOf(t)); }
        }
        return hits.ToArray();
    }

    // Finds the tempo, then the beat chain that best fits both the onsets and that tempo (Ellis, 2007).
    private double[] TrackBeats(double[] onsets)
    {
        double mean = onsets.Average();
        double deviation = Math.Max(Math.Sqrt(onsets.Average(o => (o - mean) * (o - mean))), 1e-9);
        double[] strength = onsets.Select(o => o / deviation).ToArray();
        double period = FindPeriod(onsets.Select(o => (o - mean) / deviation).ToArray());
        Bpm = 60 * FrameRate / period;
        int[] previous = new int[strength.Length];
        double[] scores = ScoreChains(strength, period, previous);
        int last = Math.Max(0, scores.Length - (int)Math.Ceiling(period));
        for (int t = last; t < scores.Length; t++) { if (scores[t] > scores[last]) { last = t; } }
        List<double> beats = new List<double>();
        for (int t = last; t >= 0; t = previous[t]) { beats.Add(TimeOf(t)); }
        beats.Reverse();
        return beats.ToArray();
    }

    private double FindPeriod(double[] strength)
    {
        int shortest = (int)(60 * FrameRate / MaxBpm), longest = (int)(60 * FrameRate / MinBpm);
        double[] fits = new double[longest + 2];
        int best = shortest;
        for (int lag = shortest; lag <= longest; lag++)
        {
            double octaves = Math.Log(60 * FrameRate / lag / PreferredBpm, 2);
            for (int t = lag; t < strength.Length; t++) { fits[lag] += strength[t] * strength[t - lag]; }
            fits[lag] *= Math.Exp(-0.5 * octaves * octaves);
            if (fits[lag] > fits[best]) { best = lag; }
        }
        double left = fits[best - 1], right = fits[best + 1], curve = left - 2 * fits[best] + right;
        bool isPeak = best > shortest && best < longest && curve < 0;
        return isPeak ? best + 0.5 * (left - right) / curve : best;
    }

    private static double[] ScoreChains(double[] strength, double period, int[] previous)
    {
        double[] scores = new double[strength.Length];
        int near = (int)(period / 2), far = (int)(period * 2);
        for (int t = 0; t < strength.Length; t++)
        {
            double best = 0;
            previous[t] = -1;
            for (int gap = near; gap <= far && gap <= t; gap++)
            {
                double stretch = Math.Log(gap / period);
                double score = scores[t - gap] - TempoTightness * stretch * stretch;
                if (score > best) { best = score; previous[t] = t - gap; }
            }
            scores[t] = strength[t] + best;
        }
        return scores;
    }
}
