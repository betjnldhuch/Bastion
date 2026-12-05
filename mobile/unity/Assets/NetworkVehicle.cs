using UnityEngine;

public sealed class NetworkVehicle : MonoBehaviour
{
    public int Model { get; private set; }
    Vector3 destination;
    Quaternion heading;
    bool placed;

    public void Place(Vector3 point, float angle)
    {
        destination = point;
        heading = Quaternion.Euler(0, -angle, 0);
        if (!placed || (transform.position - point).sqrMagnitude > 225)
            transform.SetPositionAndRotation(point, heading);
        placed = true;
    }

    void Update()
    {
        if (!placed) return;
        float blend = 1 - Mathf.Exp(-14 * Time.deltaTime);
        transform.position = Vector3.Lerp(transform.position, destination, blend);
        transform.rotation = Quaternion.Slerp(transform.rotation, heading, blend);
    }

    public void Build(int model)
    {
        Model = model;
        var body = new Color(.17f,.38f,.42f);
        var glass = new Color(.09f,.16f,.20f);
        switch (model)
        {
            case 448: case 461: case 462: case 463: case 468: case 471: case 481:
            case 509: case 510: case 521: case 522: case 523: case 581: case 586:
                Part("Рама",0,.05f,0,.4f,.42f,1.6f,body);
                Wheel(0,-.67f); Wheel(0,.67f);
                Part("Руль",0,.5f,.55f,.68f,.1f,.14f,glass);
                return;
            case 430: case 446: case 452: case 453: case 454: case 472: case 473: case 484: case 493: case 595:
                Part("Корпус",0,0,0,2,.55f,5.4f,body);
                Part("Рубка",0,.48f,-.28f,1.5f,.6f,2,glass);
                return;
            case 417: case 425: case 447: case 460: case 464: case 465: case 469: case 476:
            case 487: case 488: case 497: case 511: case 512: case 513: case 519: case 520:
            case 548: case 553: case 563: case 577: case 592: case 593:
                Part("Фюзеляж",0,0,0,1.3f,1,6,body);
                Part("Поперечина",0,.5f,0,5.8f,.12f,1,glass);
                Part("Хвост",0,.65f,-2.4f,.15f,1.3f,1,body);
                return;
        }
        bool bus = model == 431 || model == 437;
        bool truck = System.Array.IndexOf(TruckModels, model) >= 0;
        bool sport = System.Array.IndexOf(SportsModels, model) >= 0;
        float length = bus ? 8 : truck ? 6 : 4.3f;
        Part("Кузов",0,0,0,1.85f,.58f,length,body);
        Part("Кабина",0,bus || truck ? .83f : .49f,truck ? 1.6f : -.18f,
            1.62f,bus || truck ? 1.2f : sport ? .4f : .62f,bus ? 7.5f : 1.95f,glass);
        if (truck) Part("Грузовой отсек",0,.76f,-1,1.8f,1.3f,3.2f,body);
        foreach (float side in new[]{-.9f,.9f})
        {
            Wheel(side,-length*.31f); Wheel(side,length*.31f);
            Part("Фара",side*.76f,.09f,length*.5f,.32f,.17f,.08f,Color.white);
        }
    }

    static readonly int[] TruckModels = {403,408,414,422,433,443,455,456,478,482,498,499,514,515,524,525,530,531,532,543,552,578,582,588,600,609};
    static readonly int[] SportsModels = {411,415,429,451,477,480,494,502,503,506,541,555,558,559,560,562,565,587,602,603};

    void Wheel(float x,float z)
    {
        Part("Колесо",x,-.24f,z,.24f,.6f,.6f,Color.black,PrimitiveType.Sphere);
    }

    void Part(string label,float x,float y,float z,float w,float h,float d,Color color,
        PrimitiveType shape = PrimitiveType.Cube)
    {
        var part = GameObject.CreatePrimitive(shape);
        part.name = label;
        part.GetComponent<Collider>().enabled = false;
        part.transform.SetParent(transform,false);
        part.transform.localPosition = new Vector3(x,y,z);
        part.transform.localScale = new Vector3(w,h,d);
        var properties = new MaterialPropertyBlock();
        properties.SetColor("_Color",color);
        part.GetComponent<Renderer>().SetPropertyBlock(properties);
    }
}
