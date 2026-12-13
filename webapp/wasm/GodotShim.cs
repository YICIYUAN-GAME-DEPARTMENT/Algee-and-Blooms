using System;
using System.Collections.Generic;

namespace Godot
{
    public partial class RefCounted
    {
    }

    public struct Vector2I : IEquatable<Vector2I>
    {
        public int X;
        public int Y;

        public static Vector2I Zero => new(0, 0);

        public Vector2I(int x, int y)
        {
            X = x;
            Y = y;
        }

        public bool Equals(Vector2I other) => X == other.X && Y == other.Y;

        public override bool Equals(object obj) => obj is Vector2I other && Equals(other);

        public override int GetHashCode() => HashCode.Combine(X, Y);

        public static bool operator ==(Vector2I left, Vector2I right) => left.Equals(right);

        public static bool operator !=(Vector2I left, Vector2I right) => !left.Equals(right);

        public override string ToString() => $"({X}, {Y})";
    }

    public readonly struct Variant : IEquatable<Variant>
    {
        private readonly object _value;

        private Variant(object value)
        {
            _value = value;
        }

        public static implicit operator Variant(int value) => new(value);
        public static implicit operator Variant(long value) => new(value);
        public static implicit operator Variant(double value) => new(value);
        public static implicit operator Variant(float value) => new(value);
        public static implicit operator Variant(bool value) => new(value);
        public static implicit operator Variant(string value) => new(value ?? "");
        public static implicit operator Variant(Vector2I value) => new(value);
        public static implicit operator Variant(Collections.Array value) => new(value);
        public static implicit operator Variant(Collections.Dictionary value) => new(value);

        public int AsInt32() => _value switch
        {
            int i => i,
            long l => (int)l,
            double d => (int)d,
            float f => (int)f,
            bool b => b ? 1 : 0,
            string s when int.TryParse(s, out int parsed) => parsed,
            _ => 0,
        };

        public long AsInt64() => _value switch
        {
            long l => l,
            int i => i,
            double d => (long)d,
            float f => (long)f,
            bool b => b ? 1L : 0L,
            string s when long.TryParse(s, out long parsed) => parsed,
            _ => 0L,
        };

        public double AsDouble() => _value switch
        {
            double d => d,
            float f => f,
            int i => i,
            long l => l,
            string s when double.TryParse(s, out double parsed) => parsed,
            _ => 0.0,
        };

        public bool AsBool() => _value switch
        {
            bool b => b,
            int i => i != 0,
            long l => l != 0L,
            string s => bool.TryParse(s, out bool parsed) && parsed,
            _ => false,
        };

        public string AsString() => _value?.ToString() ?? "";

        public Vector2I AsVector2I() => _value is Vector2I v ? v : Vector2I.Zero;

        public Collections.Array AsGodotArray() => _value as Collections.Array ?? new Collections.Array();

        public Collections.Dictionary AsGodotDictionary() =>
            _value as Collections.Dictionary ?? new Collections.Dictionary();

        public bool Equals(Variant other) => Equals(_value, other._value);

        public override bool Equals(object obj) => obj is Variant other && Equals(other);

        public override int GetHashCode() => _value?.GetHashCode() ?? 0;

        public override string ToString() => _value?.ToString() ?? "";
    }

    public static class GD
    {
        public static void Print(params object[] what)
        {
        }

        public static void PushWarning(string message)
        {
        }

        public static void PushError(string message)
        {
        }
    }

    public static class ProjectSettings
    {
        public static string GlobalizePath(string path) => path ?? "";
    }

    public static class Time
    {
        public static ulong GetTicksMsec() => (ulong)Environment.TickCount64;
    }
}

namespace Godot.Collections
{
    public class Array : List<Variant>
    {
    }

    public class Dictionary : Dictionary<Variant, Variant>
    {
    }
}
