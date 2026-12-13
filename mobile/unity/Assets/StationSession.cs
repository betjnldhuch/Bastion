using System;
using System.Collections;
using System.Collections.Generic;
using System.Text;
using UnityEngine;
using UnityEngine.Networking;

public sealed class StationSession : MonoBehaviour
{
    [Serializable] class Join
    {
        public string nick, serverPassword, installation;
        public bool signedRequests = true;
    }
    [Serializable] class Chat { public string text; public int sequence; }
    [Serializable] class Failure { public string error, reason; }
    [Serializable] class Reply { public string token, signingKey; public Snapshot state; }
    [Serializable] class Snapshot { public string nick; public bool spawned,testWalking,canMove; public float x,y,z; public int sequence,virtualWorld,interior; public Dialog dialog; public Peer[] nearby; public string[] messages; public Vehicle[] vehicles; public Driving testDrive; }
    [Serializable] class Vehicle { public int id,model; public float x,y,z,angle; }
    [Serializable] class Driving { public bool canEnter,canControl; public int vehicleID; }
    [Serializable] class DriveRequest { public string action; public float dx,dy; public int sequence; }
    [Serializable] class Step { public float dx,dy; public int sequence; }
    [Serializable] class Peer { public string name; public float x,y,z; public int vehicleID; }
    [Serializable] class Dialog { public int id,revision,style; public string body,title,first,second; }
    [Serializable] class Answer { public int id,revision,sequence,row; public bool accepted; public string text; }

    string endpoint = "", nick = "", password = "", replyText = "", token, root, status = "";
    string signingKey;
    ulong requestCounter;

    void Authorize(UnityWebRequest request, string operation, string json)
    {
        request.SetRequestHeader("Authorization", "Bearer " + token);
        if (string.IsNullOrEmpty(signingKey)) return;

        string counter = (++requestCounter).ToString(System.Globalization.CultureInfo.InvariantCulture);
        byte[] data = Encoding.UTF8.GetBytes("bastion/v1/" + operation + "\n" + counter + "\n" + json);
        using var mac = new System.Security.Cryptography.HMACSHA256(Encoding.UTF8.GetBytes(signingKey));
        string hex = BitConverter.ToString(mac.ComputeHash(data)).Replace("-", "").ToLowerInvariant();
        request.SetRequestHeader("X-Bastion-Proof", counter + "." + hex);
    }
    bool panel, busy;
    bool chatOpen;
    string chatDraft = "";
    int pendingChatSequence;
    string pendingChatText;
    Vector2 chatScroll;
    float nextPoll;
    int row = -1;
    Vector2 scroll;
    Snapshot state;
    readonly Dictionary<string,GameObject> peers = new Dictionary<string,GameObject>();
    readonly Dictionary<int,NetworkVehicle> vehicles = new Dictionary<int,NetworkVehicle>();
    public bool DriverVisibleInCar => Online && state.testDrive != null && vehicles.ContainsKey(state.testDrive.vehicleID);
    Vector3 localOrigin, serverOrigin;
    bool anchored, releaseRequired;
    float nextStep;
    float nextWalkChange = float.PositiveInfinity;
    Vector2 lastWalkInput;
    bool sentWalkInput, paused, focused;
    void Awake() { focused = Application.isFocused; }
    void OnApplicationFocus(bool value)
    {
        focused = value;
        if (!value) releaseRequired = true;
    }
    public bool Online => token != null;
    bool HasDialog => state?.dialog != null && (!string.IsNullOrEmpty(state.dialog.title) ||
        !string.IsNullOrEmpty(state.dialog.body) || !string.IsNullOrEmpty(state.dialog.first));
    public bool CapturesInput => panel || chatOpen || HasDialog || (Online && !state.spawned);

    public void Walk(Vector3 direction)
    {
        var axes = new Vector2(direction.x,direction.z);
        if (!float.IsFinite(axes.sqrMagnitude)) return;
        axes = Vector2.ClampMagnitude(axes,1);
        bool neutral = axes.sqrMagnitude < .001f;
        if (neutral) releaseRequired = false;
        if (releaseRequired || busy || !Online || !focused || paused || pendingChatSequence > 0 ||
            !state.spawned || HasDialog) return;
        bool walking = state.canMove && state.testDrive?.canControl != true;
        if (neutral)
        {
            if (!walking || !sentWalkInput) return;
            axes = Vector2.zero;
        }
        else
        {
            bool changed = walking && (!sentWalkInput || (axes-lastWalkInput).sqrMagnitude >= .08f*.08f);
            if (CapturesInput || (Time.unscaledTime < nextStep &&
                (!changed || Time.unscaledTime < nextWalkChange))) return;
        }
        direction = new Vector3(axes.x,0,axes.y);
        if (state.testDrive?.canControl == true)
        {
            Drive("step", direction);
            return;
        }
        if (!state.testWalking && !walking) return;
        sentWalkInput = walking && !neutral;
        lastWalkInput = axes;
        var step = new Step { dx = direction.x, dy = direction.z, sequence = state.sequence + 1 };
        StartCoroutine(Post("move", JsonUtility.ToJson(step)));
    }

    void Drive(string action, Vector3 direction)
    {
        var request = new DriveRequest { action = action, dx = direction.x, dy = direction.z, sequence = state.sequence + 1 };
        StartCoroutine(Post("drive", JsonUtility.ToJson(request)));
    }

    void OnApplicationPause(bool value) { paused = value; if (value) releaseRequired = true; }

    void Update()
    {
        if (token != null && !busy && Time.unscaledTime >= nextPoll)
            StartCoroutine(Post("state","{}"));
    }

    void OnGUI()
    {
        if (chatOpen && Online && state.spawned && !HasDialog && !panel)
        {
            DrawChat();
            return;
        }
        if (!panel && !HasDialog && (!Online || state.spawned))
        {
            if (GUI.Button(new Rect(Screen.width-138,12,126,42),Online ? "Сессия" : "RP-сервер")) panel = true;
            if (Online && GUI.Button(new Rect(Screen.width-138,62,126,42),"Чат"))
                chatOpen = true;
            if (Online && (state.testDrive?.canEnter == true || state.testDrive?.canControl == true))
            {
                bool driving = state.testDrive.canControl;
                GUI.enabled = !busy && pendingChatSequence == 0;
                if (GUI.Button(new Rect(Screen.width-138,112,126,42),driving ? "Выйти из авто" : "За руль"))
                    Drive(driving ? "exit" : "enter", Vector3.zero);
                GUI.enabled = true;
            }
            return;
        }
        GUILayout.BeginArea(new Rect(10,60,Mathf.Min(440,Screen.width-20),Screen.height-80),GUI.skin.box);
        scroll = GUILayout.BeginScrollView(scroll);
        GUI.enabled = !busy;
        if (token == null)
        {
            GUILayout.Label("HTTPS-адрес компонента BastionIOS");
            endpoint = GUILayout.TextField(endpoint,256);
            GUILayout.Label("RP-ник");
            nick = GUILayout.TextField(nick,24);
            GUILayout.Label("Пароль сервера (если задан)");
            password = GUILayout.PasswordField(password,'*',128);
            if (GUILayout.Button("Войти")) Connect();
            if (GUILayout.Button("На площадь")) { panel = false; password = ""; }
        }
        else
        {
            var d = state.dialog;
            GUILayout.Label(state.spawned ? state.nick + " • Игроков рядом: " + peers.Count : "Вход на сервер");
            if (HasDialog)
            {
                GUILayout.Label(d.title);
                bool list = d.style == 2 || d.style == 4 || d.style == 5;
                if (list)
                {
                    string[] lines = (d.body ?? "").TrimEnd('\n').Split('\n');
                    int first = d.style == 5 ? 1 : 0;
                    if (first == 1) GUILayout.Label(lines[0]);
                    for (int i=first;i<lines.Length;i++)
                        if (GUILayout.Toggle(row == i-first, lines[i])) row = i-first;
                }
                else GUILayout.Label(d.body);
                if (d.style == 1) replyText = GUILayout.TextField(replyText,128);
                if (d.style == 3) replyText = GUILayout.PasswordField(replyText,'*',128);
                if ((!list || row >= 0) && GUILayout.Button(d.first ?? "ОК")) Respond(true);
                if (!string.IsNullOrEmpty(d.second) && GUILayout.Button(d.second)) Respond(false);
            }
            if (state.spawned && !HasDialog && GUILayout.Button("К игроку")) panel = false;
            if (GUILayout.Button("Выйти")) StartCoroutine(Post("leave","{}"));
        }
        GUI.enabled = true;
        GUILayout.Label(status);
        GUILayout.EndScrollView();
        GUILayout.EndArea();
    }

    void DrawChat()
    {
        var safe = Screen.safeArea;
        float width = Mathf.Min(480, safe.width - 20);
        GUILayout.BeginArea(new Rect(safe.x + 10, Screen.height - safe.yMax + 10,
            width, Mathf.Min(400, safe.height - 20)), GUI.skin.box);
        GUILayout.BeginHorizontal();
        GUILayout.Label("Чат Bastion");
        GUILayout.FlexibleSpace();
        if (GUILayout.Button("Закрыть")) chatOpen = false;
        GUILayout.EndHorizontal();
        chatScroll = GUILayout.BeginScrollView(chatScroll);
        var messages = state.messages;
        if (messages != null)
            for (int i = messages.Length - 1; i >= 0; i--)
                GUILayout.Label(messages[i] ?? "");
        GUILayout.EndScrollView();
        GUILayout.Label("Сообщение или команда /");
        GUI.enabled = !busy;
        chatDraft = GUILayout.TextField(chatDraft, 128);
        GUI.enabled = !busy && !string.IsNullOrWhiteSpace(chatDraft);
        if (GUILayout.Button("Отправить"))
        {
            var text = chatDraft.Trim();
            if (pendingChatSequence == 0 || pendingChatText != text)
            {
                pendingChatSequence = state.sequence + 1;
                pendingChatText = text;
            }
            var message = new Chat { text = text, sequence = pendingChatSequence };
            StartCoroutine(Post("chat", JsonUtility.ToJson(message)));
        }
        GUI.enabled = true;
        GUILayout.Label(status);
        GUILayout.EndArea();
    }

    void Connect()
    {
        if (!Uri.TryCreate(endpoint.Trim(),UriKind.Absolute,out var uri) || uri.Scheme != "https" ||
            uri.AbsolutePath != "/" || uri.Query.Length+uri.Fragment.Length+uri.UserInfo.Length != 0)
        { status = "Укажи HTTPS-адрес сервера без пути."; return; }
        root = uri.GetLeftPart(UriPartial.Authority) + "/bastion/v1/";
        string key = "bastion.installation." + root;
        string install = PlayerPrefs.GetString(key);
        if (install.Length == 0) { install = Guid.NewGuid().ToString(); PlayerPrefs.SetString(key,install); PlayerPrefs.Save(); }
        StartCoroutine(Post("join",JsonUtility.ToJson(new Join{nick=nick.Trim(),serverPassword=password,installation=install})));
        password = "";
    }

    void Respond(bool accept)
    {
        var d = state.dialog;
        StartCoroutine(Post("dialog",JsonUtility.ToJson(new Answer{id=d.id,revision=d.revision,
            sequence=state.sequence+1,row=row,accepted=accept,text=replyText})));
        replyText = "";
    }

    static Failure ReadFailure(UnityWebRequest request)
    {
        if (request.responseCode < 400) return null;
        try { return JsonUtility.FromJson<Failure>(request.downloadHandler.text); }
        catch (ArgumentException) { return null; }
    }

    IEnumerator Post(string op,string json)
    {
        if (busy || (pendingChatSequence > 0 && op != "chat" && op != "state" && op != "leave"))
            yield break;
        busy = true;
        float requestStarted = Time.unscaledTime;
        bool continuousWalk = false;
        int retryDelay = 0;
        try
        {
            while (true)
            {
                using var req = new UnityWebRequest(root+op,"POST");
                req.uploadHandler = new UploadHandlerRaw(Encoding.UTF8.GetBytes(json));
                req.downloadHandler = new DownloadHandlerBuffer();
                req.SetRequestHeader("Content-Type","application/json");
                if (token != null) Authorize(req, op, json);
                req.timeout = 8;
                req.redirectLimit = 0;
                yield return req.SendWebRequest();
                var failure = ReadFailure(req);
                bool addressChanged = req.responseCode == 401 && failure?.reason == "address_changed";
                bool refreshWalk = op == "move" && req.responseCode == 403;
                if (Online && op != "leave" && (refreshWalk || (addressChanged && retryDelay < 4)))
                {
                    // Only read state. A dialog can open between two movement samples.
                    releaseRequired = true;
                    sentWalkInput = false;
                    op = "state";
                    json = "{}";
                    if (addressChanged)
                    {
                        retryDelay = Math.Max(1, retryDelay * 2);
                        yield return new WaitForSecondsRealtime(retryDelay);
                    }
                    if (!Online || paused) yield break;
                    continue;
                }
                if (op=="leave" || req.responseCode==401) Clear();
                if (req.result != UnityWebRequest.Result.Success)
                {
                    status = failure?.error ?? req.error;
                    if (op == "chat" && req.responseCode >= 400) pendingChatSequence = 0;
                    if (op != "chat" || !Online) panel = true;
                    releaseRequired = true;
                    yield break;
                }
                if (op != "state") status = "";
                if (op=="leave") yield break;
                Snapshot snapshot;
                if (op=="join")
                {
                    var login = JsonUtility.FromJson<Reply>(req.downloadHandler.text);
                    if (login?.state == null || string.IsNullOrEmpty(login.token)) { status="Ошибка ответа сервера"; yield break; }
                    token = login.token;
                    signingKey = login.signingKey;
                    requestCounter = 0;
                    localOrigin = transform.position;
                    snapshot = login.state;
                }
                else snapshot = JsonUtility.FromJson<Snapshot>(req.downloadHandler.text);
                if (snapshot == null) yield break;
                if (pendingChatSequence > 0 && snapshot.sequence >= pendingChatSequence)
                {
                    if (chatDraft.Trim() == pendingChatText) chatDraft = "";
                    pendingChatSequence = 0;
                    pendingChatText = null;
                    chatScroll = Vector2.zero;
                    status = "";
                }
                else if (op == "state" && pendingChatSequence > 0)
                    pendingChatSequence = 0;
                if (snapshot.dialog?.revision != state?.dialog?.revision || snapshot.dialog?.id != state?.dialog?.id)
                { row=-1; replyText=""; scroll=Vector2.zero; }
                if (snapshot.spawned)
                {
                    Vector3 position = new Vector3(snapshot.x,snapshot.z,snapshot.y);
                    if (!anchored || state?.virtualWorld != snapshot.virtualWorld || state?.interior != snapshot.interior)
                        serverOrigin = position;
                    transform.position = localOrigin + position - serverOrigin;
                }
                if (snapshot.spawned && state?.spawned != true) panel = false;
                anchored = snapshot.spawned;
                state = snapshot;
                continuousWalk = op == "move" && snapshot.canMove;
                if (!snapshot.canMove || !snapshot.spawned) sentWalkInput = false;
                DrawVehicles();
                DrawPeers();
                yield break;
            }
        }
        finally
        {
            busy=false;
            nextPoll=Time.unscaledTime+1;
            if (op=="move" || op=="drive")
            {
                // Refresh before the 380 ms server timeout. Count network time toward both intervals.
                nextWalkChange = continuousWalk ? requestStarted + .06f : float.PositiveInfinity;
                nextStep = continuousWalk ? requestStarted + .20f : Time.unscaledTime + .26f;
            }
        }
    }

    void DrawVehicles()
    {
        var visible = new HashSet<int>();
        if (state.spawned && state.vehicles != null)
            foreach (var car in state.vehicles)
            {
                if (car == null || car.id <= 0 || !visible.Add(car.id)) continue;
                if (!vehicles.TryGetValue(car.id,out var marker) || marker.Model != car.model)
                {
                    if (marker != null) Destroy(marker.gameObject);
                    marker = new GameObject("Транспорт " + car.id).AddComponent<NetworkVehicle>();
                    marker.Build(car.model);
                    vehicles[car.id] = marker;
                }
                marker.Place(localOrigin + (new Vector3(car.x,car.z,car.y) - serverOrigin),car.angle);
            }
        foreach (int id in new List<int>(vehicles.Keys))
            if (!visible.Contains(id)) { Destroy(vehicles[id].gameObject); vehicles.Remove(id); }
    }

    void DrawPeers()
    {
        var seen = new HashSet<string>();
        if (state.spawned && state.nearby != null)
            foreach (var peer in state.nearby)
            {
                if (string.IsNullOrEmpty(peer.name) || !seen.Add(peer.name)) continue;
                if (!peers.TryGetValue(peer.name,out var marker))
                {
                    marker = GameObject.CreatePrimitive(PrimitiveType.Capsule);
                    marker.name = peer.name;
                    marker.GetComponent<Collider>().enabled = false;
                    peers.Add(peer.name,marker);
                }
                marker.SetActive(!vehicles.ContainsKey(peer.vehicleID));
                marker.transform.position = transform.position + new Vector3(peer.x-state.x,peer.z-state.z+1,peer.y-state.y);
            }
        foreach (var name in new List<string>(peers.Keys))
            if (!seen.Contains(name)) { Destroy(peers[name]); peers.Remove(name); }
    }

    void Clear()
    {
        if (Online) transform.position=localOrigin;
        sentWalkInput=false;
        nextWalkChange=float.PositiveInfinity;
        signingKey = null;
        anchored=false; panel=true; token=null; state=null; replyText=""; row=-1;
        chatOpen=false; chatDraft=""; chatScroll=Vector2.zero;
        pendingChatSequence=0; pendingChatText=null;
        foreach (var marker in peers.Values) Destroy(marker);
        peers.Clear();
        foreach (var marker in vehicles.Values) Destroy(marker.gameObject);
        vehicles.Clear();
    }
}
