#include <sdk.hpp>
#include <Impl/network_impl.hpp>
#include <Server/Components/Dialogs/dialogs.hpp>
#include <Server/Components/Checkpoints/checkpoints.hpp>
#include <Server/Components/Vehicles/vehicle_models.hpp>
#include <bitstream.hpp>
#include <openssl/rand.h>
#include "transport.hpp"
#include "text.hpp"
#include "walk_sector.hpp"
#include <algorithm>
#include <charconv>
#include <cstdlib>
#include <map>
#include <regex>
#include <vector>

namespace {
using namespace std::chrono_literals;
enum RPC { ChatCommand=50, Spawn=52, Dialog=61, DialogAnswer=62, ClientMessage=93, Chat=101,
           Spectate=124, ChooseClass=128, RequestSpawn=129, SetPos=12, SetPosZ=13, Health=14, Facing=19, Armour=66,
           SetMapIcon=56, RemoveMapIcon=144 };
constexpr int OnFoot = 207, DriverSync = 200, EnterVehicle = 26, ExitVehicle = 154;
// Dedicated disposable fixture world, never a normal RP world.
constexpr int driveTestWorld = 987654;
constexpr auto idleTimeout = 35s;
std::string plain(StringView v) { return {v.data(), v.size()}; }
StringView view(const std::string& s) { return {s.data(), s.size()}; }
const char* setting(const char* key, const char* fallback = "") {
    const char* value = std::getenv(key);
    return value && *value ? value : fallback;
}
bool matchesBan(const std::string& rule, const std::string& address) {
    auto star = rule.find('*');
    return star == std::string::npos ? rule == address : address.compare(0, star, rule, 0, star) == 0;
}
std::string makeToken() {
    unsigned char bytes[32];
    if (RAND_bytes(bytes, sizeof(bytes)) != 1) return {};
    const char digits[] = "0123456789abcdef";
    std::string token;
    for (auto b : bytes) { token += digits[b >> 4]; token += digits[b & 15]; }
    return token;
}
bool playing(IPlayer& p) { return p.getState() == PlayerState_Spawned || p.getState() == PlayerState_OnFoot; }
// Remote drivers and passengers are visible too; this does not enable native driving.
bool visiblePlayer(IPlayer& p) {
    return playing(p) || p.getState()==PlayerState_Driver || p.getState()==PlayerState_Passenger;
}
Json playerHeading(IPlayer& p) {
    const float angle = p.getRotation().ToEuler().z;
    return std::isfinite(angle) ? Json(angle) : Json(nullptr);
}

struct Session {
    std::string token, address;
    Clock::time_point touched = Clock::now(), lastSync{}, lastAction{}, lastMove{};
    std::optional<Vector3> driveOrigin;
    int sequence = 0, revision = 0;
    bool kicked = false, spawnOrdered = false, driveExitOrdered = false;
    std::optional<Vector3> position, gps;
    std::optional<float> health, armour, angle;
    std::deque<std::string> messages;
    void log(std::string message) {
        if (messages.size() >= 24) messages.pop_front();
        messages.push_back(std::move(message));
    }
};

class IOSNetwork final : public Impl::Network, public INetworkComponent, public CoreEventHandler {
    ICore* core_ = nullptr;
    IVehiclesComponent* vehicles_ = nullptr;
    Transport transport_;
    std::map<int,Session> sessions_;
    std::map<std::string,Clock::time_point> lastJoin_, temporaryBans_;
    bool active_ = false;
    bool testWalking_ = false, testDriving_ = false;
    bool stationWalking_ = false;
    std::optional<WalkSector> walkSector_;

    bool canWalk(IPlayer& p, const Session& s) const {
        if (!walkSector_ || (!stationWalking_ && !(testWalking_ && s.address == "127.0.0.1")))
            return false;
        auto* dialogs = queryExtension<IPlayerDialogData>(p);
        if (!playing(p) || !p.getControllable() || !(s.health.value_or(p.getHealth()) > 0) ||
            s.kicked || s.spawnOrdered || s.position || s.angle ||
            p.getVirtualWorld() != walkSector_->world || p.getInterior() != walkSector_->interior ||
            (dialogs && dialogs->getActiveID() != INVALID_DIALOG_ID)) return false;
        const auto pos = p.getPosition();
        return walkSector_->stepHeight(pos.x, pos.y, pos.z, pos.x, pos.y).has_value();
    }

    bool crossesVehicle(IPlayer& p, Vector3 from, Vector3 to) const {
        if (!vehicles_) return false;
        for (auto* car : *vehicles_) {
            if (car->getVirtualWorld() != p.getVirtualWorld() || car->getInterior() != p.getInterior() ||
                !car->isStreamedInForPlayer(p) || car->isRespawning()) continue;
            const auto center = car->getPosition();
            Vector3 size;
            if (!Impl::getVehicleModelInfo(car->getModel(), VehicleModelInfo_Size, size)) continue;
            // A conservative sphere also covers tipped vehicles. The player can step away
            // if a moving car has already entered the player's standing volume.
            const float radius = glm::length(size) * .5f + .35f;
            const auto offset = from - center, delta = to - from;
            if (!std::isfinite(radius) || !(glm::length(offset) <= radius + glm::length(delta))) continue;
            const float toward = -glm::dot(offset, delta);
            const float length2 = glm::dot(delta, delta);
            if (toward <= 0 || !(length2 > 0)) continue;
            const auto closest = offset + delta * std::clamp(toward / length2, 0.f, 1.f);
            if (glm::dot(closest, closest) < radius * radius) return true;
        }
        return false;
    }

    bool driveTestZone(IPlayer& p, const Session& s) const {
        return testDriving_ && s.address=="127.0.0.1" &&
            p.getVirtualWorld()==driveTestWorld && p.getInterior()==0 && !s.kicked;
    }

    bool driveTestControls(IPlayer& p, const Session& s) const {
        auto* dialogs=queryExtension<IPlayerDialogData>(p);
        return driveTestZone(p,s) && p.getControllable() && !s.spawnOrdered && !s.position &&
            (!dialogs || dialogs->getActiveID()==INVALID_DIALOG_ID);
    }

    IVehicle* currentTestCar(IPlayer& p, const Session& s) const {
        if (!driveTestZone(p,s) || s.driveExitOrdered || !s.driveOrigin || p.getState()!=PlayerState_Driver) return nullptr;
        auto* data=queryExtension<IPlayerVehicleData>(p);
        auto* car=data ? data->getVehicle() : nullptr;
        if (!car || data->getSeat()!=0 || car->getDriver()!=&p || car->getModel()!=411 ||
            car->getVirtualWorld()!=driveTestWorld || car->getInterior()!=0 ||
            !car->isStreamedInForPlayer(p) || car->isDead() || car->isRespawning() ||
            car->getTrailer() || !car->getPassengers().empty()) return nullptr;
        return car;
    }

    IVehicle* availableTestCar(IPlayer& p, const Session& s) const {
        if (!vehicles_ || !driveTestControls(p,s) || p.getState()!=PlayerState_OnFoot) return nullptr;
        IVehicle* result=nullptr;
        for (auto* car : *vehicles_) {
            if (car->getModel()!=411 || car->getVirtualWorld()!=driveTestWorld || car->getInterior()!=0 ||
                !car->isStreamedInForPlayer(p) || car->isOccupied() || car->isDead() ||
                car->isRespawning() || car->getTrailer() ||
                !(glm::distance(car->getPosition(),p.getPosition())<=3.0f)) continue;
            // Do not guess which car to use if the fixture is ambiguous.
            if (result) return nullptr;
            result=car;
        }
        return result;
    }

    bool sendDriver(IPlayer& p, Session& s, IVehicle& car, Vector3 pos, float yaw) {
        const GTAQuat rotation(0,0,yaw);
        const auto health=car.getHealth();
        if (!std::isfinite(health) || health<=0 || !std::isfinite(yaw)) return false;
        NetworkBitStream bs;
        bs.writeUINT16(car.getID()); bs.writeUINT16(0); bs.writeUINT16(0); bs.writeUINT16(0);
        // Incoming driver packet is the raw quaternion, not the compressed
        // quaternion used by open.mp for outgoing packets.
        bs.writeVEC4(Vector4(rotation.q.w,rotation.q.x,rotation.q.y,rotation.q.z));
        bs.writeVEC3(pos); bs.writeVEC3(Vector3(0)); bs.writeFLOAT(health);
        // open.mp-network's readCompressedPercentPair() reads TWO uint8_t values.
        // Its writeCompressedPercentPair() is the asymmetric outgoing format
        // (one nibble per value). Using it here shortened the incoming packet
        // by one byte and shifted weapon, siren, trailer and hydra fields.
        auto percent=[](float v) -> uint8_t {
            return std::isfinite(v) ? static_cast<uint8_t>(std::clamp(v,0.f,100.f)) : 0;
        };
        bs.writeUINT8(percent(s.health.value_or(p.getHealth())));
        bs.writeUINT8(percent(s.armour.value_or(p.getArmour())));
        bs.writeUINT8(p.getArmedWeapon() & 63); bs.writeUINT8(0); bs.writeUINT8(0);
        bs.writeUINT16(0); bs.writeUINT32(0);
        s.health.reset(); s.armour.reset(); s.angle.reset();
        return receive(p,DriverSync,bs,false);
    }

    bool banned(const std::string& address) {
        auto& config = core_->getConfig();
        for (size_t i = 0; i < config.getBansCount(); ++i)
            if (matchesBan(plain(config.getBan(i).address), address)) return true;
        for (const auto& b : temporaryBans_)
            if (b.second > Clock::now() && matchesBan(b.first, address)) return true;
        return false;
    }

    bool receive(IPlayer& p, int id, NetworkBitStream& bs, bool rpc = true) {
        if (!inEventDispatcher.stopAtFalse([&](NetworkInEventHandler* h) {
            bs.resetReadPointer();
            return rpc ? h->onReceiveRPC(p,id,bs) : h->onReceivePacket(p,id,bs);
        })) return false;
        auto& events = rpc ? rpcInEventDispatcher : packetInEventDispatcher;
        return events.stopAtFalse(id,[&](SingleNetworkInEventHandler* h) {
            bs.resetReadPointer(); return h->onReceive(p,bs);
        });
    }

    void drop(int id, PeerDisconnectReason reason) {
        auto it = sessions_.find(id);
        if (it == sessions_.end()) return;
        sessions_.erase(it);
        if (auto* p = core_->getPlayers().get(id))
            networkEventDispatcher.dispatch(&NetworkEventHandler::onPeerDisconnect,*p,reason);
    }

    Json snapshot(IPlayer& p, const Session& s) {
        Json dialog = nullptr, nearby = Json::array(), vehicles = Json::array();
        auto* dialogs = queryExtension<IPlayerDialogData>(p);
        if (dialogs && dialogs->getActiveID() != INVALID_DIALOG_ID) {
            int id; DialogStyle style; StringView title, body, first, second;
            dialogs->get(id,style,title,body,first,second);
            dialog = {{"id",id},{"revision",s.revision},{"style",int(style)},{"title",utf8(plain(title))},
                      {"body",utf8(plain(body))},{"first",utf8(plain(first))},{"second",utf8(plain(second))}};
        }
        const bool spawned = visiblePlayer(p);
        const auto pos = p.getPosition();
        if (spawned) {
            for (auto* other : core_->getPlayers().entries()) {
                if (other == &p || !visiblePlayer(*other) || other->getVirtualWorld() != p.getVirtualWorld()
                    || other->getInterior() != p.getInterior() || !other->isStreamedInForPlayer(p)) continue;
                auto at = other->getPosition();
                const auto distance = glm::distance(pos,at);
                if (!std::isfinite(distance) || distance>80) continue;
                Json vehicleID=nullptr, seat=nullptr;
                if (other->getState()==PlayerState_Driver || other->getState()==PlayerState_Passenger) {
                    if (auto* vd=queryExtension<IPlayerVehicleData>(*other)) {
                        if (auto* car=vd->getVehicle(); car && car->getVirtualWorld()==p.getVirtualWorld()
                            && car->getInterior()==p.getInterior() && car->isStreamedInForPlayer(p)) {
                            vehicleID=car->getID(); seat=vd->getSeat();
                        }
                    }
                }
                nearby.push_back({{"name",utf8(plain(other->getName()))},{"x",at.x},{"y",at.y},{"z",at.z},
                    {"heading",playerHeading(*other)},{"skin",other->getSkin()},
                    {"vehicleID",vehicleID},{"seat",seat}});
                if (nearby.size() == 48) break;
            }
        }
        // Only send vehicles already streamed to this player by open.mp.
        if (spawned && vehicles_) {
            std::vector<std::pair<float, IVehicle*>> candidates;
            for (auto* v : *vehicles_) {
                if (v->getVirtualWorld() != p.getVirtualWorld() || v->getInterior() != p.getInterior()
                    || !v->isStreamedInForPlayer(p) || v->isDead() || v->isRespawning()) continue;
                const auto at = v->getPosition();
                const auto angle = v->getZAngle();
                const auto distance = glm::distance(pos,at);
                if (!std::isfinite(distance) || !std::isfinite(angle) || distance>80) continue;
                candidates.emplace_back(distance,v);
            }
            const auto count = std::min<size_t>(48,candidates.size());
            std::partial_sort(candidates.begin(),candidates.begin()+count,candidates.end(),
                [](const auto& a, const auto& b) {
                    return a.first == b.first ? a.second->getID()<b.second->getID() : a.first<b.first;
                });
            for (size_t i=0;i<count;++i) {
                auto* v=candidates[i].second;
                const auto at=v->getPosition();
                const auto health=v->getHealth();
                vehicles.push_back({{"id",v->getID()},{"model",v->getModel()},
                    {"x",at.x},{"y",at.y},{"z",at.z},{"angle",v->getZAngle()},
                    {"occupied",v->isOccupied()},{"health",std::isfinite(health)?Json(health):Json(nullptr)}});
            }
        }
        // Read actual checkpoint state from open.mp, not client-reported completion.
        Json checkpoint = nullptr, raceCheckpoint = nullptr;
        if (spawned) {
            if (auto* data = queryExtension<IPlayerCheckpointData>(p)) {
                auto encodeCheckpoint = [](const ICheckpointDataBase& cp) -> Json {
                    if (!cp.isEnabled()) return nullptr;
                    const auto point = cp.getPosition();
                    const auto radius = cp.getRadius();
                    if (!std::isfinite(point.x) || !std::isfinite(point.y) || !std::isfinite(point.z)
                        || !std::isfinite(radius) || radius <= 0) return nullptr;
                    return {{"x",point.x},{"y",point.y},{"z",point.z},{"radius",radius},{"inside",cp.isPlayerInside()}};
                };
                checkpoint = encodeCheckpoint(data->getCheckpoint());
                raceCheckpoint = encodeCheckpoint(data->getRaceCheckpoint());
            }
        }
        auto* driven=currentTestCar(p,s);
        auto* available=availableTestCar(p,s);
        return {{"nick",plain(p.getName())},{"spawned",spawned},{"x",pos.x},{"y",pos.y},{"z",pos.z},
                {"dialog",dialog},{"messages",s.messages},{"nearby",nearby},{"sequence",s.sequence},
                {"virtualWorld",p.getVirtualWorld()},{"interior",p.getInterior()},
                {"heading",playerHeading(p)},{"skin",p.getSkin()},
                {"testWalking",testWalking_ && canWalk(p,s)},{"stationWalking",stationWalking_ && canWalk(p,s)},
                {"vehicles",vehicles},
                {"testDrive",{{"canEnter",available!=nullptr},{"vehicleID",driven?Json(driven->getID()):Json(nullptr)},
                              {"canControl",driven && driveTestControls(p,s)}}},
                {"gps",spawned && s.gps ? Json{{"x",s.gps->x},{"y",s.gps->y},{"z",s.gps->z}} : Json(nullptr)},
                {"checkpoint",checkpoint},{"raceCheckpoint",raceCheckpoint},
                {"health",s.health.value_or(p.getHealth())},{"armour",s.armour.value_or(p.getArmour())}};
    }

    Reply join(Call& call) {
        auto now = Clock::now();
        if (banned(call.address)) return errorReply(403,"Доступ к серверу закрыт.");
        auto last = lastJoin_.find(call.address);
        if (last != lastJoin_.end() && now-last->second < 2s) return errorReply(429,"Подожди перед повторным входом.");
        if (lastJoin_.size() >= 512 && last == lastJoin_.end()) return errorReply(503,"Сервер занят.");
        lastJoin_[call.address] = now;
        if (sessions_.size() >= 32) return errorReply(503,"Нет свободных мест для iOS.");
        const auto name = call.data.value("nick",std::string());
        const auto password = call.data.value("serverPassword",std::string());
        const auto device = call.data.value("installation",std::string());
        static const std::regex rpName("[A-Z][a-z]+_[A-Z][a-z]+");
        static const std::regex installID("[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}");
        if (name.size()<6 || name.size()>24 || !std::regex_match(name,rpName) || !std::regex_match(device,installID))
            return errorReply(400,"Проверь ник Имя_Фамилия.");
        auto& config = core_->getConfig();
        auto* maxPlayers = config.getInt("max_players");
        if (maxPlayers && int(core_->getPlayers().entries().size()) >= *maxPlayers)
            return errorReply(503,"Сервер заполнен.");
        const std::string expected = plain(config.getString("password"));
        if (!expected.empty() && (password.size()!=expected.size() || CRYPTO_memcmp(password.data(),expected.data(),expected.size())!=0))
            return errorReply(403,"Проверь пароль сервера.");
        PeerNetworkData data{};
        data.network = this;
        data.networkID.address.ipv6 = call.address.find(':') != std::string::npos;
        if (!PeerAddress::FromString(data.networkID.address,view(call.address)))
            return errorReply(400,"Неизвестный адрес подключения.");
        data.networkID.port = static_cast<unsigned short>(call.port);
        PeerRequestParams params{};
        // This is a first-party transport with ordinary game accounts and the standard 0.3.7 game data layout.
        params.version = ClientVersion::ClientVersion_SAMP_037;
        params.versionName = "Bastion iOS/1"; params.name = view(name); params.serial = view(device);
        params.bot = false; params.isUsingOfficialClient = false; params.isUsingOmp = false;
        auto* allow = config.getBool("network.allow_037_clients");
        auto* artwork = config.getBool("artwork.enable");
        if (artwork && *artwork && (!allow || !*allow)) return errorReply(403,"Сервер требует другой набор игровых моделей.");
        auto token = makeToken();
        if (token.empty()) return errorReply(503,"Не удалось открыть сессию.");
        auto [result,p] = core_->getPlayers().requestPlayer(data,params);
        if (result!=NewConnectionResult_Success || !p) return errorReply(409,"Ник уже занят или сервер отклонил вход.");
        auto& s = sessions_[p->getID()];
        s.token=token; s.address=call.address;
        networkEventDispatcher.dispatch(&NetworkEventHandler::onPeerConnect,*p);
        if (!s.kicked) {
            NetworkBitStream bs; bs.writeUINT16(0);
            receive(*p,ChooseClass,bs);
        }
        if (s.kicked) { drop(p->getID(),PeerDisconnectReason_Kicked); return errorReply(403,"Сервер отклонил вход."); }
        return {200,{{"token",token},{"state",snapshot(*p,s)}}};
    }

    Reply perform(Call& call) {
        if (call.operation=="join") return join(call);
        auto it=std::find_if(sessions_.begin(),sessions_.end(),[&](const auto& entry) {
            const auto& s=entry.second;
            return !s.kicked && s.address==call.address && call.token.size()==64
                && CRYPTO_memcmp(s.token.data(),call.token.data(),64)==0;
        });
        if (it==sessions_.end()) return errorReply(401,"Сессия завершена. Войди снова.");
        const int id=it->first;
        auto& s=it->second;
        s.touched=Clock::now();
        if (call.operation=="leave") { drop(id,PeerDisconnectReason_Quit); return {200,Json::object()}; }
        auto* p=core_->getPlayers().get(id);
        if (!p || banned(call.address)) { drop(id,PeerDisconnectReason_Kicked); return errorReply(403,"Доступ закрыт."); }
        if (call.operation=="state") return {200,snapshot(*p,s)};
        auto sequence=call.data.value("sequence",-1);
        if (sequence==s.sequence && sequence>0) return {200,snapshot(*p,s)};
        if (sequence!=s.sequence+1) return errorReply(409,"Обнови состояние сессии.");
        if (s.touched-s.lastAction<150ms) return errorReply(429,"Подожди перед следующим действием.");
        s.lastAction=s.touched;
        if (call.operation=="dialog") {
            auto* dialogs=queryExtension<IPlayerDialogData>(*p);
            int dialogID=call.data.value("id",-1), row=call.data.value("row",-1);
            if (!dialogs || dialogID<0 || dialogID!=dialogs->getActiveID() || s.revision!=call.data.value("revision",-1))
                return errorReply(409,"Окно уже изменилось.");
            auto input=gameText(call.data.value("text",std::string()),128);
            if (!input || row < -1 || row > 32766) return errorReply(400,"Проверь введённый текст.");
            const bool accepted = call.data.value("accepted", false);
            if (!accepted && row == -1) {
                int activeID;
                DialogStyle style;
                StringView title, body, first, second;
                dialogs->get(activeID, style, title, body, first, second);
                // A dismissed HTML list can have no selection. open.mp still
                // expects a valid list index when the right button is used.
                if (!body.empty() && (style == DialogStyle_LIST || style == DialogStyle_TABLIST
                    || style == DialogStyle_TABLIST_HEADERS)) row = 0;
            }
            NetworkBitStream bs; bs.writeINT16(dialogID); bs.writeUINT8(accepted?1:0);
            bs.writeINT16(row); bs.writeDynStr8(view(*input));
            if (!receive(*p,DialogAnswer,bs)) return errorReply(409,"Сервер отклонил ответ.");
        } else if (call.operation=="move") {
            if (!canWalk(*p,s)) return errorReply(403,"Сейчас ходьба в этом месте недоступна.");
            const auto dx=call.data.value("dx",0.0), dy=call.data.value("dy",0.0);
            const auto length=std::hypot(dx,dy);
            if (!std::isfinite(length) || length<0.01 || length>1.001)
                return errorReply(400,"Некорректное направление.");
            if (s.touched-s.lastMove<250ms) return errorReply(429,"Слишком частые шаги.");
            const auto pos=p->getPosition();
            // Fixed server-side step: never accept client coordinates, velocity, height or time.
            Vector3 target(pos.x+float(dx*0.45),pos.y+float(dy*0.45),pos.z);
            const auto height=walkSector_->stepHeight(pos.x,pos.y,pos.z,target.x,target.y);
            if (!height) return errorReply(403,"Проход закрыт или нет опоры.");
            target.z=*height;
            if (stationWalking_ && crossesVehicle(*p,pos,target))
                return errorReply(403,"Путь перекрыт транспортом.");
            s.lastMove=s.touched;
            s.position=target;
            // GTA yaw is 0 north and 90 west; derive it from the validated step.
            s.angle=float(std::fmod(std::atan2(-dx,dy)*180.0/3.141592653589793+360.0,360.0));
            sync(*p,s,s.touched,true);
        } else if (call.operation=="drive") {
            if (!driveTestControls(*p,s)) return errorReply(403,"Вождение только на изолированном тестовом полигоне.");
            const auto action=call.data.value("action",std::string());
            if (action=="enter") {
                auto* car=availableTestCar(*p,s);
                if (!car) return errorReply(403,"Нет свободной тестовой машины.");
                const auto carID=car->getID();
                NetworkBitStream bs; bs.writeUINT16(carID); bs.writeUINT8(0);
                if (!receive(*p,EnterVehicle,bs)) return errorReply(409,"Посадка отклонена.");
                // Recheck after the actual Pawn enter callback.
                car=availableTestCar(*p,s);
                if (!car || car->getID()!=carID) return errorReply(409,"Машина больше недоступна.");
                s.driveExitOrdered=false;
                s.driveOrigin=car->getPosition();
                s.lastMove=s.touched;
                if (!sendDriver(*p,s,*car,car->getPosition(),car->getZAngle())) {
                    // No retry with a different packet/vehicle or bypass of Pawn.
                    if (p->getState()!=PlayerState_Driver) s.driveOrigin.reset();
                    else s.driveExitOrdered=true;
                    core_->logLn(LogLevel::Message,"[BastionIOS] Test driver packet rejected.");
                    return errorReply(409,"Сервер отклонил пакет посадки.");
                }
                if (!currentTestCar(*p,s)) {
                    if (p->getState()!=PlayerState_Driver) s.driveOrigin.reset();
                    else s.driveExitOrdered=true;
                    core_->logLn(LogLevel::Message,"[BastionIOS] Test driver entry denied after callbacks: state=%d, exit=%d",
                        int(p->getState()),int(s.driveExitOrdered));
                    return errorReply(409,"Игровой мод не разрешил посадку.");
                }
            } else if (action=="step") {
                auto* car=currentTestCar(*p,s);
                if (!car) return errorReply(403,"Ты не водитель тестовой машины.");
                const auto dx=call.data.value("dx",0.0), dy=call.data.value("dy",0.0);
                const auto length=std::hypot(dx,dy);
                if (!std::isfinite(length) || length<0.01 || length>1.001)
                    return errorReply(400,"Некорректное направление.");
                if (s.touched-s.lastMove<250ms) return errorReply(429,"Слишком частые шаги.");
                const auto pos=car->getPosition();
                const Vector3 target(pos.x+float(dx*0.35),pos.y+float(dy*0.35),pos.z);
                if (!(glm::distance(*s.driveOrigin,target)<=8.0f))
                    return errorReply(403,"Граница тестового полигона.");
                const auto yaw=float(std::fmod(std::atan2(-dx,dy)*180.0/3.141592653589793+360.0,360.0));
                if (!sendDriver(*p,s,*car,target,yaw)) return errorReply(409,"Сервер отклонил шаг.");
                s.lastMove=s.touched;
            } else if (action=="exit") {
                auto* car=currentTestCar(*p,s);
                if (!car) return errorReply(403,"Ты не водитель тестовой машины.");
                const auto pos=car->getPosition();
                NetworkBitStream bs; bs.writeUINT16(car->getID());
                if (!receive(*p,ExitVehicle,bs)) return errorReply(409,"Выход отклонён.");
                s.driveOrigin.reset();
                // Use the fixture's flat ground, not client-reported exit coordinates.
                if (!s.position) s.position=Vector3(pos.x+1.8f,pos.y,pos.z);
                if (!sendOnFoot(*p,s)) return errorReply(409,"Сервер отклонил выход.");
            } else return errorReply(400,"Неизвестное действие транспорта.");
        } else if (call.operation=="chat") {
            if (!visiblePlayer(*p)) return errorReply(403,"Сначала войди в мир.");
            auto text=gameText(call.data.value("text",std::string()),128);
            if (!text || text->empty()) return errorReply(400,"Сообщение должно быть длиной до 128 символов.");
            NetworkBitStream bs;
            if (text->front()=='/') bs.writeDynStr32(view(*text)); else bs.writeDynStr8(view(*text));
            receive(*p,text->front()=='/'?ChatCommand:Chat,bs);
        } else return errorReply(404,"Неизвестная операция.");
        s.sequence=sequence;
        if (s.kicked) return errorReply(401,"Сервер завершил сессию.");
        return {200,snapshot(*p,s)};
    }

    void sync(IPlayer& p, Session& s, Clock::time_point now, bool force = false) {
        if (s.spawnOrdered) {
            s.spawnOrdered=false;
            NetworkBitStream bs; receive(p,Spawn,bs);
        }
        if (s.kicked || (!force && now-s.lastSync<250ms)) return;
        s.lastSync=now;
        if (p.getState()==PlayerState_Driver && s.driveOrigin) {
            if (auto* car=currentTestCar(p,s); car && !s.position && !s.driveExitOrdered) {
                sendDriver(p,s,*car,car->getPosition(),car->getZAngle());
                return;
            }
            // A rejected or server-cancelled driver session must not keep
            // sending vehicle packets. Retain the origin until on-foot sync
            // succeeds so the next tick can acknowledge an interrupted exit.
            s.driveExitOrdered=true;
            if (sendOnFoot(p,s)) s.driveOrigin.reset();
            return;
        }
        if (!playing(p)) return;
        s.driveOrigin.reset();
        sendOnFoot(p,s);
    }

    bool sendOnFoot(IPlayer& p, Session& s) {
        // Idle sync acknowledges only the position, orientation and vitals assigned by the server.
        const Vector3 pos=s.position.value_or(p.getPosition());
        const GTAQuat rotation=s.angle ? GTAQuat(0,0,*s.angle) : p.getRotation();
        NetworkBitStream bs;
        bs.writeUINT16(0); bs.writeUINT16(0); bs.writeUINT16(0); bs.writeVEC3(pos);
        bs.writeVEC4(Vector4(rotation.q.w,rotation.q.x,rotation.q.y,rotation.q.z));
        auto byte=[](float n){return static_cast<uint8_t>(std::clamp(n,0.0f,255.0f));};
        bs.writeUINT8(byte(s.health.value_or(p.getHealth()))); bs.writeUINT8(byte(s.armour.value_or(p.getArmour())));
        bs.writeUINT8(p.getArmedWeapon() & 63); bs.writeUINT8(0);
        bs.writeVEC3(Vector3(0)); bs.writeVEC3(Vector3(0)); bs.writeUINT16(0); bs.writeUINT16(0); bs.writeUINT16(0);
        s.position.reset(); s.health.reset(); s.armour.reset(); s.angle.reset();
        return receive(p,OnFoot,bs,false);
    }

    void capture(Session& s, int id, Span<uint8_t> data) {
        if (id==Dialog) { ++s.revision; return; }
        if (id==71) { if (s.driveOrigin) s.driveExitOrdered=true; return; } // RemovePlayerFromVehicle
        if (!data.data() || data.size()==0) return;
        NetworkBitStream bs(data.data(),unsigned((data.size()+7)/8),false);
        if (id==RequestSpawn || id==Spectate) {
            uint32_t value=0;
            if (bs.readUINT32(value) && ((id==RequestSpawn && (value==1 || value==2)) || (id==Spectate && value==0))) s.spawnOrdered=true;
        } else if (id==SetPos || id==SetPosZ) {
            Vector3 pos;
            if (bs.readPosVEC3(pos)) s.position=pos;
        } else if (id==SetMapIcon) {
            // Bastion gps.inc reserves map icon slot 99 (waypoint type 41).
            uint8_t slot, type;
            Vector3 point;
            if (bs.readUINT8(slot) && slot==99 && bs.readVEC3(point) && bs.readUINT8(type)) {
                if (type==41 && std::isfinite(point.x) && std::isfinite(point.y) && std::isfinite(point.z))
                    s.gps=point;
                else s.gps.reset();
            }
        } else if (id==RemoveMapIcon) {
            uint8_t slot;
            if (bs.readUINT8(slot) && slot==99) s.gps.reset();
        } else if (id==Health || id==Armour || id==Facing) {
            float val;
            if (bs.readFLOAT(val) && std::isfinite(val)) (id==Health?s.health:(id==Armour?s.armour:s.angle))=val;
        } else if (id==ClientMessage) {
            uint32_t color; HybridString<256> message;
            if (bs.readUINT32(color) && bs.readDynStr32(message)) s.log(utf8(plain(StringView(message))));
        } else if (id==Chat) {
            uint16_t sender; HybridString<128> message;
            if (bs.readUINT16(sender) && bs.readDynStr8(message)) {
                auto* other=core_->getPlayers().get(sender);
                s.log((other?utf8(plain(other->getName()))+": ":"")+utf8(plain(StringView(message))));
            }
        }
    }

    bool sent(IPlayer* p, int id, Span<uint8_t> bytes, bool isRPC) {
        NetworkBitStream bs(bytes.data(),unsigned((bytes.size()+7)/8),false);
        if (!outEventDispatcher.stopAtFalse([&](NetworkOutEventHandler* h) {
            bs.resetReadPointer(); return isRPC?h->onSendRPC(p,id,bs):h->onSendPacket(p,id,bs);
        })) return false;
        auto& disp=isRPC?rpcOutEventDispatcher:packetOutEventDispatcher;
        return disp.stopAtFalse(id,[&](SingleNetworkOutEventHandler* h){bs.resetReadPointer();return h->onSend(p,bs);});
    }
public:
    IOSNetwork() : Impl::Network(256,256) {}
    UID getUID() override { return 0x5ea631198be740d1ULL; }
    StringView componentName() const override { return "BastionIOS"; }
    SemanticVersion componentVersion() const override { return {0,3,0,0}; }
    INetwork* getNetwork() override { return this; }
    ENetworkType getNetworkType() const override { return ENetworkType_End; } // A separate non-legacy transport.
    void onLoad(ICore* core) override { core_=core; }
    void onInit(IComponentList* components) override { vehicles_=components->queryComponent<IVehiclesComponent>(); }
    void onFree(IComponent* component) override { if (component==vehicles_) vehicles_=nullptr; }
    void onReady() override {
        const char* cert=setting("BASTION_IOS_CERT"), *key=setting("BASTION_IOS_KEY");
        if (!*cert || !*key) { core_->logLn(LogLevel::Message,"[BastionIOS] Set BASTION_IOS_CERT and BASTION_IOS_KEY to enable HTTPS."); return; }
        std::string portText=setting("BASTION_IOS_PORT","8443");
        int port=0;
        auto parsed=std::from_chars(portText.data(),portText.data()+portText.size(),port);
        const char* addr=setting("BASTION_IOS_BIND","127.0.0.1");
        if (parsed.ec!=std::errc{} || parsed.ptr!=portText.data()+portText.size() || port<1 || port>65535
            || !transport_.start(addr,port,cert,key)) {
            core_->logLn(LogLevel::Error,"[BastionIOS] Could not start TLS listener."); return;
        }
        testWalking_ = std::string(addr) == "127.0.0.1" && std::string(setting("BASTION_IOS_TEST_WALK")) == "1";
        if (testWalking_) {
            walkSector_=WalkSector::load(setting("BASTION_IOS_WALK_SECTOR"));
            if (!walkSector_) core_->logLn(LogLevel::Warning,"[BastionIOS] No valid walk sector; on-foot movement disabled.");
        }
        else {
            const char* configured = setting("BASTION_IOS_STATION_SECTOR");
            const char* path = *configured ? configured : "scriptfiles/ios/station-walk.json";
            if (*configured || std::ifstream(path).good()) {
                walkSector_ = WalkSector::load(path);
                stationWalking_ = walkSector_.has_value();
                if (stationWalking_)
                    core_->logLn(LogLevel::Message,"[BastionIOS] Station walking enabled (%d x %d cells).",walkSector_->side,walkSector_->side);
                else
                    core_->logLn(LogLevel::Warning,"[BastionIOS] Invalid station walk sector; on-foot movement disabled.");
            }
        }
        testDriving_ = testWalking_ && std::string(setting("BASTION_IOS_TEST_DRIVE")) == "1";
        active_=true; core_->getEventDispatcher().addEventHandler(this);
        core_->logLn(LogLevel::Message,"[BastionIOS] Listening at %s:%d",addr,port);
    }
    void onTick(Microseconds,TimePoint) override {
        const auto now=Clock::now();
        for (auto it=sessions_.begin();it!=sessions_.end();) {
            int id=it->first; auto& s=it++->second;
            if (s.kicked || now-s.touched>idleTimeout) { drop(id,s.kicked?PeerDisconnectReason_Kicked:PeerDisconnectReason_Timeout); continue; }
            if (auto* p=core_->getPlayers().get(id)) sync(*p,s,now);
        }
        for (auto it=lastJoin_.begin();it!=lastJoin_.end();) {
            if (now-it->second>10s) it=lastJoin_.erase(it); else ++it;
        }
        for (auto it=temporaryBans_.begin();it!=temporaryBans_.end();) {
            if (now>=it->second) it=temporaryBans_.erase(it); else ++it;
        }
        for (auto& call:transport_.take()) {
            Reply reply=errorReply(503,"Время ожидания истекло.");
            if (Clock::now()<call->deadline) {
                try { reply=perform(*call); }
                catch (const Json::exception&) { reply=errorReply(400,"Проверь данные запроса."); }
            }
            call->reply.set_value(std::move(reply));
        }
    }
    void reset() override { while (!sessions_.empty()) drop(sessions_.begin()->first,PeerDisconnectReason_Quit); }
    void free() override {
        transport_.stop();
        if (active_) core_->getEventDispatcher().removeEventHandler(this);
        sessions_.clear();
        delete this;
    }
    bool sendRPC(IPlayer& p,int id,Span<uint8_t> b,int,bool dispatch=true) override {
        if (dispatch && !sent(&p,id,b,true)) return false;
        auto it=sessions_.find(p.getID());
        if (it==sessions_.end()) return false;
        capture(it->second,id,b); return true;
    }
    bool broadcastRPC(int id,Span<uint8_t> b,int,const IPlayer* except=nullptr,bool dispatch=true) override {
        if (dispatch && !sent(nullptr,id,b,true)) return false;
        for(auto& entry:sessions_) if(!except || except->getID()!=entry.first) capture(entry.second,id,b);
        return true;
    }
    bool sendPacket(IPlayer& p,Span<uint8_t> b,int,bool dispatch=true) override {
        return !b.empty() && (!dispatch || sent(&p,b[0],b,false));
    }
    bool broadcastPacket(Span<uint8_t> b,int,const IPlayer* =nullptr,bool dispatch=true) override {
        return !b.empty() && (!dispatch || sent(nullptr,b[0],b,false));
    }
    NetworkStats getStatistics(IPlayer* =nullptr) override { return {}; }
    unsigned getPing(const IPlayer&) override { return 0; }
    void disconnect(const IPlayer& p) override {
        auto it=sessions_.find(p.getID()); if(it!=sessions_.end()) it->second.kicked=true;
    }
    void ban(const BanEntry& b,Milliseconds expire=Milliseconds(0)) override {
        auto rule=plain(b.address);
        temporaryBans_[rule]=expire.count()>0?Clock::now()+expire:Clock::time_point::max();
        for (auto& entry:sessions_) if(matchesBan(rule,entry.second.address)) entry.second.kicked=true;
    }
    void unban(const BanEntry& b) override { temporaryBans_.erase(plain(b.address)); }
    void update() override {}
};
}
COMPONENT_ENTRY_POINT() { return new IOSNetwork(); }
