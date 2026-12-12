#if BASTION_DIRECT_LAB && (UNITY_EDITOR || DEBUG)
using System;
using System.Runtime.InteropServices;
using System.Threading;
using UnityEngine;

// Only attached by the Station lab build. One worker owns the native session.
// No scene or Unity API calls on the socket thread.
public sealed class DirectWalkLab : MonoBehaviour
{
#if UNITY_IOS && !UNITY_EDITOR
    const string Plugin = "__Internal";
#else
    const string Plugin = "BastionDirect";
#endif
    [DllImport(Plugin, CallingConvention = CallingConvention.Cdecl)]
    static extern IntPtr bastion_walk_open(ushort port);
    [DllImport(Plugin, CallingConvention = CallingConvention.Cdecl)]
    static extern int bastion_walk_tick(IntPtr session, float right, float forward,
        out float x, out float y, out float z);
    [DllImport(Plugin, CallingConvention = CallingConvention.Cdecl)]
    static extern void bastion_walk_close(IntPtr session);

    readonly object gate = new object();
    volatile bool closing;
    Vector3 input, displacement, start;
    int inputTime, status;
    bool paused, focused, requireRelease;
    public int Status { get { lock (gate) return status; } }

    void Start()
    {
        start = transform.position;
        focused = Application.isFocused;
        if (!ushort.TryParse(Environment.GetEnvironmentVariable("BASTION_LAB_PORT"), out ushort port))
            port = 17777;
        new Thread(() => Run(port)) { IsBackground = true, Name = "Bastion loopback" }.Start();
    }

    void Run(ushort port)
    {
        IntPtr session = IntPtr.Zero;
        try
        {
            session = bastion_walk_open(port);
            if (session == IntPtr.Zero) return;
            Vector3? origin = null;
            while (!closing)
            {
                Vector3 axes;
                lock (gate)
                    axes = unchecked((uint)(Environment.TickCount - inputTime)) < 150 ? input : Vector3.zero;
                int result = bastion_walk_tick(session, axes.x, axes.z, out float x, out float y, out float z);
                if (result < 0) return;
                if (result == 1)
                {
                    var point = new Vector3(x,z,y);
                    origin ??= point;
                    lock (gate)
                    {
                        displacement = point - origin.Value;
                        status = 1;
                    }
                }
                Thread.Sleep(8);
            }
            bastion_walk_tick(session,0,0,out _,out _,out _);
        }
        catch (Exception error) when (error is DllNotFoundException || error is EntryPointNotFoundException ||
                                      error is BadImageFormatException) { }
        finally
        {
            if (session != IntPtr.Zero) bastion_walk_close(session);
            lock (gate) status = -1;
        }
    }

    public void Step(Vector3 direction)
    {
        if (direction.sqrMagnitude < .001f) requireRelease = false;
        lock (gate)
        {
            input = !paused && focused && !requireRelease && status == 1 ? direction : Vector3.zero;
            inputTime = Environment.TickCount;
            if (status == 1) transform.position = start + displacement;
        }
    }

    void ResetInput()
    {
        requireRelease = true;
        lock (gate) input = Vector3.zero;
    }

    void OnApplicationPause(bool value) { paused = value; if (value) ResetInput(); }
    void OnApplicationFocus(bool value) { focused = value; if (!value) ResetInput(); }
    void OnDisable() { ResetInput(); }
    void OnDestroy() { closing = true; }

    void OnGUI()
    {
        int state = Status;
        GUI.Box(new Rect(12,88,310,42), state == 1 ? "RakNet • локальный тест" :
            state == 0 ? "Подключение к open.mp…" : "Нет связи с тестовым open.mp");
    }
}
#endif
