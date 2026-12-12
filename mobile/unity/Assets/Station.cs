using UnityEngine;

public sealed class Station : MonoBehaviour
{
    CharacterController player;
    StationSession session;
#if BASTION_DIRECT_LAB && (UNITY_EDITOR || DEBUG)
    DirectWalkLab direct;
#endif
    Camera view;
    Transform avatar;
    float yaw, gravity, pitch = 26;
    int walkingFinger = -1;
    Vector2 origin, stick;
    readonly Color brick = new Color(.62f, .32f, .20f);
    readonly Color steel = new Color(.12f, .25f, .26f);
    readonly Color stone = new Color(.78f, .70f, .55f);

    void Start()
    {
        Application.targetFrameRate = 60;
        Screen.orientation = ScreenOrientation.LandscapeLeft;
        RenderSettings.ambientLight = new Color(.70f, .69f, .66f);
        var sun = new GameObject("Вечернее солнце").AddComponent<Light>();
        sun.type = LightType.Directional;
        sun.color = new Color(1, .85f, .66f);
        sun.transform.rotation = Quaternion.Euler(38, -32, 0);
        sun.shadows = LightShadows.Soft;
        Box("Площадь", 0,-.5f,0, 54,1,76, stone);
        Box("Вокзал", -10,3,6, 10,6,32, brick);
        Box("Карниз", -10,6,6, 11,.45f,33, stone);
        Box("Навес", -2,3.9f,6, 7,.24f,35, steel);
        for (int z = -8; z <= 20; z += 4)
        {
            Box("Окно", -4.94f,2.5f,z, .14f,2.5f,2.3f, steel);
            Box("Колонна", 1,.95f*2,z, .22f,3.8f,.22f, steel);
        }
        for (int z = -32; z <= 32; z++)
            Box("Шпала", 6,.05f,z, 2.7f,.1f,.24f, brick);
        foreach (float x in new[]{5.2f,6.8f})
            Box("Рельс", x,.15f,0, .09f,.22f,66, steel);
        foreach (int z in new[]{-5,5,15})
        {
            Box("Скамья", -3,.48f,z, .8f,.22f,2.8f, brick);
            Box("Спинка", -3.4f,.85f,z, .14f,.7f,2.8f, brick);
        }
        player = new GameObject("Игрок").AddComponent<CharacterController>();
        player.height = 1.8f;
        player.radius = .32f;
        player.center = Vector3.up * .9f;
        player.transform.position = new Vector3(0,.1f,-16);
        session = player.gameObject.AddComponent<StationSession>();
#if BASTION_DIRECT_LAB && (UNITY_EDITOR || DEBUG)
        session.enabled = false;
        direct = player.gameObject.AddComponent<DirectWalkLab>();
#endif
        avatar = new GameObject("Персонаж").transform;
        avatar.SetParent(player.transform, false);
        Body("Куртка", new Vector3(0,1.12f,0), new Vector3(.65f,.78f,.38f), steel);
        Body("Голова", new Vector3(0,1.67f,0), Vector3.one*.40f, stone);
        foreach (float x in new[]{-.16f,.16f})
            Body("Нога", new Vector3(x,.4f,0), new Vector3(.25f,.8f,.3f), Color.gray);
        view = new GameObject("Камера").AddComponent<Camera>();
        view.clearFlags = CameraClearFlags.SolidColor;
        view.backgroundColor = new Color(.69f,.79f,.84f);
    }

    void Box(string title,float x,float y,float z,float w,float h,float d,Color color)
    {
        var item = GameObject.CreatePrimitive(PrimitiveType.Cube);
        item.name = title;
        item.transform.SetParent(transform,false);
        item.transform.localPosition = new Vector3(x,y,z);
        item.transform.localScale = new Vector3(w,h,d);
        Tint(item,color);
    }

    static void Tint(GameObject item, Color color)
    {
        var props = new MaterialPropertyBlock();
        props.SetColor("_Color", color);
        item.GetComponent<Renderer>().SetPropertyBlock(props);
    }

    void Body(string title,Vector3 position,Vector3 size,Color color)
    {
        var item = GameObject.CreatePrimitive(PrimitiveType.Sphere);
        item.name = title;
        item.GetComponent<Collider>().enabled = false;
        item.transform.SetParent(avatar,false);
        item.transform.localPosition = position;
        item.transform.localScale = size;
        Tint(item,color);
    }

    void Update()
    {
        bool showAvatar = !session.DriverVisibleInCar;
        if (avatar.gameObject.activeSelf != showAvatar)
            avatar.gameObject.SetActive(showAvatar);
        Vector2 move = new Vector2((Input.GetKey(KeyCode.D)?1:0)-(Input.GetKey(KeyCode.A)?1:0),
            (Input.GetKey(KeyCode.W)?1:0)-(Input.GetKey(KeyCode.S)?1:0));
        float radius = Mathf.Max(40,Screen.height*.12f);
        if (session.CapturesInput) { walkingFinger = -1; stick = Vector2.zero; }
        if (Input.touchCount == 0) { walkingFinger = -1; stick = Vector2.zero; }
        foreach (var t in Input.touches)
        {
            if (session.CapturesInput) break;
            if (t.phase == TouchPhase.Began && t.position.x < Screen.width*.5f && walkingFinger < 0)
            {
                walkingFinger = t.fingerId;
                origin = t.position;
            }
            if (t.fingerId == walkingFinger)
            {
                stick = Vector2.ClampMagnitude((t.position-origin)/radius,1);
                if (t.phase == TouchPhase.Ended || t.phase == TouchPhase.Canceled)
                { walkingFinger = -1; stick = Vector2.zero; }
            }
            else if (t.position.x > Screen.width*.5f)
            {
                yaw += t.deltaPosition.x * 150f / Screen.height;
                pitch = Mathf.Clamp(pitch - t.deltaPosition.y * 90f / Screen.height, 6, 68);
            }
        }
        if (!session.CapturesInput && Input.touchCount == 0 && Input.GetMouseButton(1))
        {
            yaw += Input.GetAxis("Mouse X") * 3;
            pitch = Mathf.Clamp(pitch - Input.GetAxis("Mouse Y") * 2, 6, 68);
        }
        var input = Vector2.ClampMagnitude(move + stick,1);
        if (session.CapturesInput) input = Vector2.zero;
        var heading = Quaternion.Euler(0,yaw,0);
        var direction = heading * new Vector3(input.x,0,input.y);
        if (direction.sqrMagnitude > .001f)
            avatar.rotation = Quaternion.LookRotation(direction);
#if BASTION_DIRECT_LAB && (UNITY_EDITOR || DEBUG)
        direct.Step(direction);
#else
        if (session.Online) session.Walk(direction);
        else
        {
            gravity = player.isGrounded ? -2 : gravity + Physics.gravity.y * Time.deltaTime;
            player.Move((direction * 4.5f + Vector3.up * gravity)*Time.deltaTime);
        }
        if (!session.Online && player.transform.position.y < -4)
        {
            player.enabled = false;
            player.transform.position = new Vector3(0,.1f,-16);
            player.enabled = true;
            gravity = 0;
        }
#endif
        Vector3 focus = player.transform.position + Vector3.up * 1.5f;
        Vector3 offset = Quaternion.Euler(pitch,yaw,0) * (Vector3.back * 4.5f);
        float reach = offset.magnitude;
        if (Physics.SphereCast(focus,.12f,offset.normalized,out var hit,reach))
            reach = Mathf.Max(.2f,hit.distance-.1f);
        view.transform.position = focus + offset.normalized * reach;
        view.transform.LookAt(focus);
    }

    void OnGUI()
    {
        var label = new GUIStyle(GUI.skin.box) { fontSize = Mathf.Clamp(Screen.height/40,14,32) };
        GUI.Box(new Rect(12,12,Screen.width*.67f,label.fontSize*2),"БАСТИОН   /   Вокзальная площадь",label);
        string help = Application.isMobilePlatform ? "Слева — ходьба     Справа — обзор" : "WASD — ходьба     Правая кнопка мыши — обзор";
        GUI.Box(new Rect(12,Screen.height-label.fontSize*2-12,Screen.width*.7f,label.fontSize*2),help,label);
    }
}
