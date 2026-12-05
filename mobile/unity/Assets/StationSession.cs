using System;
using System.Collections;
using System.Collections.Generic;
using System.Text;
using UnityEngine;
using UnityEngine.Networking;

public sealed class StationSession : MonoBehaviour
{
    [Serializable] class Join { public string nick, serverPassword, installation; }
    [Serializable] class Reply { public string token; public Snapshot state; }
    [Serializable] class Snapshot { public string nick; public bool spawned; public float x,y,z; public int sequence; public Dialog dialog; public Peer[] nearby; }
    [Serializable] class Peer { public string name; public float x,y,z; }
    [Serializable] class Dialog { public int id,revision,style; public string body,title,first,second; }
    [Serializable] class Answer { public int id,revision,sequence,row; public bool accepted; public string text; }

    string endpoint = "", nick = "", password = "", replyText = "", token, root, status = "";
    bool panel, busy;
    float nextPoll;
    int row = -1;
    Vector2 scroll;
    Snapshot state;
    readonly Dictionary<string,GameObject> peers = new Dictionary<string,GameObject>();
    public bool CapturesInput => panel || token != null;

    void Update()
    {
        if (token != null && !busy && Time.unscaledTime >= nextPoll)
            StartCoroutine(Post("state","{}"));
    }

    void OnGUI()
    {
        if (!panel && token == null)
        {
            if (GUI.Button(new Rect(Screen.width-138,12,126,42),"RP-сервер")) panel = true;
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
            if (d != null && !string.IsNullOrEmpty(d.title))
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
            if (GUILayout.Button("Выйти")) StartCoroutine(Post("leave","{}"));
        }
        GUI.enabled = true;
        GUILayout.Label(status);
        GUILayout.EndScrollView();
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

    IEnumerator Post(string op,string json)
    {
        if (busy) yield break;
        busy = true;
        try
        {
            using (var req = new UnityWebRequest(root+op,"POST"))
            {
                req.uploadHandler = new UploadHandlerRaw(Encoding.UTF8.GetBytes(json));
                req.downloadHandler = new DownloadHandlerBuffer();
                req.SetRequestHeader("Content-Type","application/json");
                if (token != null) req.SetRequestHeader("Authorization","Bearer "+token);
                req.timeout = 8;
                req.redirectLimit = 0;
                yield return req.SendWebRequest();
                if (op=="leave" || req.responseCode==401) Clear();
                if (req.result != UnityWebRequest.Result.Success)
                { status = "Ошибка подключения: " + req.error; yield break; }
                status = "";
                if (op=="leave") yield break;
                Snapshot snapshot;
                if (op=="join")
                {
                    var login = JsonUtility.FromJson<Reply>(req.downloadHandler.text);
                    if (login?.state == null || string.IsNullOrEmpty(login.token)) { status="Ошибка ответа сервера"; yield break; }
                    token = login.token;
                    snapshot = login.state;
                }
                else snapshot = JsonUtility.FromJson<Snapshot>(req.downloadHandler.text);
                if (snapshot == null) yield break;
                if (snapshot.dialog?.revision != state?.dialog?.revision || snapshot.dialog?.id != state?.dialog?.id)
                { row=-1; replyText=""; scroll=Vector2.zero; }
                state = snapshot;
                DrawPeers();
            }
        }
        finally { busy=false; nextPoll=Time.unscaledTime+1; }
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
                marker.transform.position = transform.position + new Vector3(peer.x-state.x,peer.z-state.z+1,peer.y-state.y);
            }
        foreach (var name in new List<string>(peers.Keys))
            if (!seen.Contains(name)) { Destroy(peers[name]); peers.Remove(name); }
    }

    void Clear()
    {
        token=null; state=null; replyText=""; row=-1;
        foreach (var marker in peers.Values) Destroy(marker);
        peers.Clear();
    }
}
