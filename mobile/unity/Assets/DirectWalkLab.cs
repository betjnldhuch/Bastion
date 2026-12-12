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
    static extern IntPtr bastion_rp_open(ushort port, int observer);
    [DllImport(Plugin, CallingConvention = CallingConvention.Cdecl)]
    static extern int bastion_dialog(IntPtr session, out int style, [Out] byte[] body, int capacity);
    [DllImport(Plugin, CallingConvention = CallingConvention.Cdecl)]
    static extern int bastion_respond(IntPtr session, int revision, int row, byte[] text, int length);
    [DllImport(Plugin, CallingConvention = CallingConvention.Cdecl)]
    static extern int bastion_peer(IntPtr session, out float x, out float y, out float z);
    [DllImport(Plugin, CallingConvention = CallingConvention.Cdecl)]
    static extern int bastion_walk_tick(IntPtr session, float right, float forward,
        out float x, out float y, out float z);
    [DllImport(Plugin, CallingConvention = CallingConvention.Cdecl)]
    static extern void bastion_walk_close(IntPtr session);

    readonly object gate = new object();
    volatile bool closing;
    Vector3 input, displacement, start;
    Vector3? peerDisplacement;
    Transform peer;
    bool roleplay;
    int inputTime, status;
    bool paused, focused, requireRelease;
    public int Status { get { lock (gate) return status; } }

    void Start()
    {
        start = transform.position;
        roleplay = Environment.GetEnvironmentVariable("BASTION_LAB_RP") == "fixture";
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
            session = roleplay ? bastion_rp_open(port, 0) : bastion_walk_open(port);
            if (session == IntPtr.Zero) return;
            // Only for the local disposable database, never a user's RP password.
            var password = System.Text.Encoding.ASCII.GetBytes(Guid.NewGuid().ToString("N").Substring(0,16));
            var buffer = new byte[8192];
            var timer = System.Diagnostics.Stopwatch.StartNew();
            long replyAt = 0;
            int replies = 0;
            Vector3? origin = null;
            while (!closing)
            {
                Vector3 axes;
                lock (gate)
                    axes = unchecked((uint)(Environment.TickCount - inputTime)) < 150 ? input : Vector3.zero;
                int result = bastion_walk_tick(session, axes.x, axes.z, out float x, out float y, out float z);
                if (result < 0) return;
                if (roleplay && timer.ElapsedMilliseconds >= replyAt)
                {
                    int revision = bastion_dialog(session, out int style, buffer, buffer.Length);
                    if (revision < 0) return;
                    if (revision > 0)
                    {
                        int row = style == 2 || style == 4 || style == 5 ? 0 : -1;
                        if (++replies > 16 || bastion_respond(session, revision, row,
                            password, style == 3 ? password.Length : 0) != 1) return;
                        replyAt = timer.ElapsedMilliseconds + 200;
                    }
                }
                if (result == 1)
                {
                    var point = new Vector3(x,z,y);
                    origin ??= point;
                    Vector3? remote = null;
                    if (roleplay && bastion_peer(session, out float px, out float py, out float pz) == 1)
                        remote = new Vector3(px,pz,py) - origin.Value;
                    lock (gate)
                    {
                        peerDisplacement = remote;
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
        Vector3? remote;
        lock (gate)
        {
            input = !paused && focused && !requireRelease && status == 1 ? direction : Vector3.zero;
            inputTime = Environment.TickCount;
            if (status == 1) transform.position = start + displacement;
            remote = status == 1 ? peerDisplacement : null;
        }
        if (!remote.HasValue)
        {
            if (peer) peer.gameObject.SetActive(false);
            return;
        }
        if (!peer)
        {
            peer = Instantiate(transform.Find("Персонаж"));
            peer.name = "Port_Observer";
            var jacket = peer.Find("Куртка").GetComponent<Renderer>();
            var block = new MaterialPropertyBlock();
            block.SetColor("_Color", new Color(.96f,.36f,.13f));
            jacket.SetPropertyBlock(block);
            peer.gameObject.SetActive(false);
        }
        var target = start + remote.Value;
        if (!peer.gameObject.activeSelf) peer.position = target;
        peer.gameObject.SetActive(true);
        var travel = Vector3.ProjectOnPlane(target-peer.position,Vector3.up);
        if (travel.sqrMagnitude > .0001f) peer.rotation = Quaternion.LookRotation(travel);
        peer.position = Vector3.MoveTowards(peer.position,target,Time.unscaledDeltaTime*6);
    }

    void ResetInput()
    {
        requireRelease = true;
        lock (gate) input = Vector3.zero;
    }

    void OnApplicationPause(bool value) { paused = value; if (value) ResetInput(); }
    void OnApplicationFocus(bool value) { focused = value; if (!value) ResetInput(); }
    void OnDisable() { ResetInput(); }
    void OnDestroy() { closing = true; if (peer) Destroy(peer.gameObject); }

    void OnGUI()
    {
        int state = Status;
        GUI.Box(new Rect(12,88,310,42), state == 1 ? (roleplay ? "Bastion RP • локальный тест" : "RakNet • локальный тест") :
            state == 0 ? "Подключение к open.mp…" : "Нет связи с тестовым open.mp");
    }
}
#endif
