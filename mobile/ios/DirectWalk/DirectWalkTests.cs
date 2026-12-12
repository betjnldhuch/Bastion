using System.Collections;
using NUnit.Framework;
using UnityEngine;
using UnityEngine.TestTools;

public sealed class DirectWalkTests
{
    [UnityTest]
    public IEnumerator StationFollowsOnlyServerMovement()
    {
        var station = (MonoBehaviour)new GameObject("Test").AddComponent(
            System.Type.GetType("Station, Assembly-CSharp", true));
        yield return null;
        station.enabled = false;
        var player = GameObject.Find("Игрок");
        var lab = (MonoBehaviour)player.GetComponent("DirectWalkLab");
        Assert.That(lab, Is.Not.Null);
        Assert.That(((MonoBehaviour)player.GetComponent("StationSession")).enabled, Is.False);
        var status = lab.GetType().GetProperty("Status");
        var step = lab.GetType().GetMethod("Step");
        void Input(Vector3 axes) => step.Invoke(lab, new object[] { axes });
        int State() => (int)status.GetValue(lab);
        float deadline = Time.realtimeSinceStartup + 12;
        while (State() == 0 && Time.realtimeSinceStartup < deadline) yield return null;
        Assert.That(State(), Is.EqualTo(1));
        lab.SendMessage("OnApplicationFocus", true);
        Input(Vector3.zero);
        Vector3 origin = player.transform.position;
        foreach (var direction in new[] { Vector3.forward, Vector3.right })
        {
            float until = Time.realtimeSinceStartup + .6f;
            while (Time.realtimeSinceStartup < until)
            {
                Input(direction);
                yield return null;
            }
        }
        lab.SendMessage("OnApplicationPause", true);
        Input(Vector3.right);
        yield return new WaitForSecondsRealtime(.25f);
        lab.SendMessage("OnApplicationPause", false);
        Input(Vector3.right);
        Vector3 stop = player.transform.position;
        Assert.That(stop.x - origin.x, Is.InRange(.5f, 2.5f));
        Assert.That(stop.z - origin.z, Is.InRange(.5f, 2.5f));
        Assert.That(stop.y, Is.EqualTo(origin.y).Within(.001f));
        float end = Time.realtimeSinceStartup + .4f;
        while (Time.realtimeSinceStartup < end)
        {
            Input(Vector3.right);
            yield return null;
        }
        Assert.That(State(), Is.EqualTo(1));
        Assert.That(Vector3.Distance(stop,player.transform.position), Is.LessThan(.01f));
        Input(Vector3.zero);
        Object.Destroy(player);
        Object.Destroy(station.gameObject);
        yield return null;
    }
}
