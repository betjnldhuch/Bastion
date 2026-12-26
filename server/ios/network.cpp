#include <sstream>
#include <sdk.hpp>
#include <Server/Components/Vehicles/vehicle_seats.hpp>
#include <Impl/network_impl.hpp>
#include <Server/Components/Dialogs/dialogs.hpp>
#include <Server/Components/Checkpoints/checkpoints.hpp>
#include <Server/Components/Vehicles/vehicles.hpp>
#include <bitstream.hpp>
#include <openssl/rand.h>
#include <openssl/hmac.h>
#include <cstdint>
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
std::string hexSHA256(const unsigned char (&bytes)[32]) {
    const char digits[] = "0123456789abcdef";
    std::string result;
    result.reserve(64);
    for (auto b : bytes) { result += digits[b >> 4]; result += digits[b & 15]; }
    return result;
}
std::string makeToken() {
    unsigned char bytes[32];
    if (RAND_bytes(bytes, sizeof(bytes)) != 1) return {};
    return hexSHA256(bytes);
}

// This counter covers every HTTP request. The game sequence still counts only actions.
std::optional<uint64_t> signedCounter(const Call& call, const std::string& key) {
    const auto dot = call.proof.find('.');
    if (dot == std::string::npos || dot == 0 || call.proof[0] == '0' || call.proof.size() != dot + 65)
        return std::nullopt;
    uint64_t counter = 0;
    const auto* end = call.proof.data() + dot;
    auto parsed = std::from_chars(call.proof.data(), end, counter);
    if (parsed.ec != std::errc{} || parsed.ptr != end) return std::nullopt;

    const auto message = "bastion/v1/" + call.operation + "\n" + call.proof.substr(0, dot) + "\n" + call.rawBody;
    unsigned char mac[32];
    unsigned int length = 0;
    if (!HMAC(EVP_sha256(), key.data(), static_cast<int>(key.size()),
              reinterpret_cast<const unsigned char*>(message.data()), message.size(), mac, &length)
        || length != sizeof(mac)) return std::nullopt;
    const auto expected = hexSHA256(mac);
    if (CRYPTO_memcmp(expected.data(), end + 1, expected.size()) != 0) return std::nullopt;
    return counter;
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
    std::string token, address, joinAddress, signingKey;
    uint64_t lastCounter = 0, networkChanges = 0;
    Clock::time_point touched = Clock::now(), lastSync{}, lastAction{}, lastMove{};
    Vector3 walkInput{0};
    Clock::time_point inputAt{};
    int inputWorld = 0, inputInterior = 0;
    bool walking = false;
    std::optional<int> vehicleID;
    int seat=0;
    uint32_t pendingKey=0, syncKey=0;
    bool releaseKey=false;
    float steer=0, pedal=0, speed=0;
    int driveWorld=0, driveInterior=0;
    std::map<int,bool> doorLocks;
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
    bool walkingEnabled_ = false, drivingEnabled_ = false;
    std::vector<WalkSector> walkSectors_;

    bool canMove(IPlayer& p, const Session& s) const {
        auto* dialogs = queryExtension<IPlayerDialogData>(p);
        return walkingEnabled_ && p.getControllable()
            && playing(p) && !s.kicked
            && !s.spawnOrdered && !s.position && (!dialogs || dialogs->getActiveID() == INVALID_DIALOG_ID);
    }

    bool driveControls(IPlayer& p, const Session& s) const {
        auto* dialogs=queryExtension<IPlayerDialogData>(p);
        return drivingEnabled_ && !s.kicked && p.getControllable() && !s.spawnOrdered && !s.position &&
            (!dialogs || dialogs->getActiveID()==INVALID_DIALOG_ID);
    }

    bool usableCar(IPlayer& p, IVehicle& car) const {
        return car.getVirtualWorld()==p.getVirtualWorld() && car.getInterior()==p.getInterior()
            && car.isStreamedInForPlayer(p) && !car.isDead() && !car.isRespawning()
            && car.getHealth()>0 && !car.getTrailer();
    }

    IVehicle* currentCar(IPlayer& p, const Session& s) const {
        if (!s.vehicleID || s.driveExitOrdered || p.getState()!=(s.seat ? PlayerState_Passenger : PlayerState_Driver)) return nullptr;
        auto* data=queryExtension<IPlayerVehicleData>(p);
        auto* car=data ? data->getVehicle() : nullptr;
        return car && car->getID()==*s.vehicleID && data->getSeat()==s.seat && (s.seat || car->getDriver()==&p)
            && usableCar(p,*car) ? car : nullptr;
    }

    int freePassengerSeat(IVehicle& car) const {
        const int seats=Impl::getVehiclePassengerSeats(car.getModel());
        if (seats==0xff) return 0;
        uint64_t occupied=0;
        for (auto* passenger:car.getPassengers()) {
            auto* data=queryExtension<IPlayerVehicleData>(*passenger);
            if (!data || data->getSeat()<1 || data->getSeat()>63) return 0;
            occupied |= uint64_t(1)<<data->getSeat();
        }
        for (int seat=1;seat<=std::min(seats,63);++seat)
            if (!(occupied & (uint64_t(1)<<seat))) return seat;
        return 0;
    }

    bool canKey(IPlayer& p, const Session& s) const {
        auto* dialogs=queryExtension<IPlayerDialogData>(p);
        return (playing(p) || currentCar(p,s)) && p.getControllable() && !s.kicked &&
            !s.spawnOrdered && !s.position && (!dialogs || dialogs->getActiveID()==INVALID_DIALOG_ID);
    }

    IVehicle* availableCar(IPlayer& p, const Session& s, bool passenger=false) const {
        if (!vehicles_ || !driveControls(p,s) || !playing(p)) return nullptr;
        float nearest=3.f;
        IVehicle* result=nullptr;
        for (auto* car : *vehicles_) {
            if (!usableCar(p,*car) || (passenger ? !freePassengerSeat(*car) : car->getDriver()!=nullptr) || car->getParams().doors==1) continue;
            const auto lock=s.doorLocks.find(car->getID());
            if (lock!=s.doorLocks.end() && lock->second) continue;
            const float distance=glm::distance(car->getPosition(),p.getPosition());
            if (!(distance<=nearest) || (result && distance==nearest && result->getID()<car->getID())) continue;
            nearest=distance;
            result=car;
        }
        return result;
    }

    static uint8_t percent(float v) {
        return std::isfinite(v) ? static_cast<uint8_t>(std::clamp(v,0.f,100.f)) : 0;
    }

    bool sendPassenger(IPlayer& p, Session& s, IVehicle& car) {
        NetworkBitStream bs;
        bs.writeUINT16(car.getID());
        bs.writeUINT8(s.seat); // bits 6 and 7 (drive-by and cuffed) clear
        bs.writeUINT8((p.getArmedWeapon() & 63) | ((s.syncKey>>16)<<6));
        bs.writeUINT8(percent(s.health.value_or(p.getHealth())));
        bs.writeUINT8(percent(s.armour.value_or(p.getArmour())));
        bs.writeUINT16(0); bs.writeUINT16(0); bs.writeUINT16(uint16_t(s.syncKey));
        bs.writeVEC3(car.getPosition());
        s.health.reset(); s.armour.reset();
        return bs.GetNumberOfBitsUsed()==24*8 && receive(p,211,bs,false);
    }

    bool sendDriver(IPlayer& p, Session& s, IVehicle& car, Vector3 pos, float yaw, Vector3 velocity=Vector3(0)) {
        const GTAQuat rotation(0,0,yaw);
        const auto health=car.getHealth();
        if (!std::isfinite(health) || health<=0 || !std::isfinite(yaw)) return false;
        NetworkBitStream bs;
        bs.writeUINT16(car.getID()); bs.writeUINT16(0); bs.writeUINT16(0); bs.writeUINT16(uint16_t(s.syncKey));
        // Incoming driver packet is the raw quaternion, not the compressed
        // quaternion used by open.mp for outgoing packets.
        bs.writeVEC4(Vector4(rotation.q.w,rotation.q.x,rotation.q.y,rotation.q.z));
        bs.writeVEC3(pos); bs.writeVEC3(velocity); bs.writeFLOAT(health);
        // open.mp-network's readCompressedPercentPair() reads TWO uint8_t values.
        // Its writeCompressedPercentPair() is the asymmetric outgoing format
        // (one nibble per value). Using it here shortened the incoming packet
        // by one byte and shifted weapon, siren, trailer and hydra fields.
        if (bs.GetNumberOfBitsUsed()!=52*8) return false;
        bs.writeUINT8(percent(s.health.value_or(p.getHealth())));
        bs.writeUINT8(percent(s.armour.value_or(p.getArmour())));
        bs.writeUINT8((p.getArmedWeapon() & 63) | ((s.syncKey>>16)<<6)); bs.writeUINT8(0); bs.writeUINT8(0);
        bs.writeUINT16(0); bs.writeUINT32(0);
        s.health.reset(); s.armour.reset(); s.angle.reset();
        return bs.GetNumberOfBitsUsed()==63*8 && receive(p,DriverSync,bs,false);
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
                nearby.push_back({{"id",other->getID()},{"name",utf8(plain(other->getName()))},{"x",at.x},{"y",at.y},{"z",at.z},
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
                const auto paint=v->getColour();
                auto colourIndex=[](int value) {
                    return value>=0 && value<=255 ? Json(value) : Json(nullptr);
                };
                vehicles.push_back({{"id",v->getID()},{"model",v->getModel()},
                    {"color1",colourIndex(paint.first)},{"color2",colourIndex(paint.second)},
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
        auto* driven=currentCar(p,s);
        auto* available=availableCar(p,s);
        return {{"nick",plain(p.getName())},{"spawned",spawned},{"x",pos.x},{"y",pos.y},{"z",pos.z},
                {"dialog",dialog},{"messages",s.messages},{"nearby",nearby},{"sequence",s.sequence},
                {"networkChanges",s.networkChanges},
                {"virtualWorld",p.getVirtualWorld()},{"interior",p.getInterior()},
                {"heading",playerHeading(p)},{"skin",p.getSkin()},
                {"canKey",canKey(p,s)},{"canMove",canMove(p,s)},{"vehicles",vehicles},
                {"drive",{{"canEnterPassenger",availableCar(p,s,true)!=nullptr},{"seat",driven?Json(s.seat):Json(nullptr)},{"canEnter",available!=nullptr},{"vehicleID",driven?Json(driven->getID()):Json(nullptr)},
                              {"canControl",driven && !s.seat && driveControls(p,s)}}},
                {"gps",spawned && s.gps ? Json{{"x",s.gps->x},{"y",s.gps->y},{"z",s.gps->z}} : Json(nullptr)},
                {"checkpoint",checkpoint},{"raceCheckpoint",raceCheckpoint},
                {"money",p.getMoney()},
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
        const bool signRequests = call.data.value("signedRequests", false);
        auto token = makeToken();
        auto signingKey = signRequests ? makeToken() : std::string();
        if (token.empty() || (signRequests && signingKey.empty()))
            return errorReply(503,"Не удалось открыть сессию.");
        auto [result,p] = core_->getPlayers().requestPlayer(data,params);
        if (result!=NewConnectionResult_Success || !p) return errorReply(409,"Ник уже занят или сервер отклонил вход.");
        auto& s = sessions_[p->getID()];
        s.token = token;
        s.address = s.joinAddress = call.address;
        s.signingKey = std::move(signingKey);
        networkEventDispatcher.dispatch(&NetworkEventHandler::onPeerConnect,*p);
        if (!s.kicked) {
            NetworkBitStream bs; bs.writeUINT16(0);
            receive(*p,ChooseClass,bs);
        }
        if (s.kicked) { drop(p->getID(),PeerDisconnectReason_Kicked); return errorReply(403,"Сервер отклонил вход."); }
        Json login = {{"token",token},{"state",snapshot(*p,s)}};
        if (signRequests) login["signingKey"] = s.signingKey;
        return {200,std::move(login)};
    }

    Reply perform(Call& call) {
        if (call.operation=="join") return join(call);
        auto it=std::find_if(sessions_.begin(),sessions_.end(),[&](const auto& entry) {
            const auto& s=entry.second;
            return !s.kicked && call.token.size()==64
                && CRYPTO_memcmp(s.token.data(),call.token.data(),64)==0;
        });
        if (it==sessions_.end()) return errorReply(401,"Сессия завершена. Войди снова.");
        const int id=it->first;
        auto& s=it->second;
        if (!s.signingKey.empty()) {
            auto counter = signedCounter(call, s.signingKey);
            if (!counter) return errorReply(401,"Сервер отклонил подпись сессии.");
            if (*counter <= s.lastCounter) return errorReply(409,"Запрос устарел. Обнови состояние.");
            s.lastCounter = *counter;
        } else if (s.address != call.address) {
            return {401,{{"reason","address_changed"},
                         {"error","Сменился адрес подключения. Вернись в прежнюю сеть или войди заново."}}};
        }
        if (call.operation=="leave") { drop(id,PeerDisconnectReason_Quit); return {200,Json::object()}; }
        auto* p=core_->getPlayers().get(id);
        // open.mp keeps the peer's original address. Retain its restrictions after roaming.
        if (!p || banned(call.address) || (s.joinAddress != call.address && banned(s.joinAddress))
            || (s.address != call.address && s.address != s.joinAddress && banned(s.address))) {
            drop(id,PeerDisconnectReason_Kicked);
            return errorReply(403,"Доступ закрыт.");
        }
        if (s.address != call.address) {
            s.address = call.address;
            ++s.networkChanges;
        }
        s.touched=Clock::now();
        if (call.operation=="state") return {200,snapshot(*p,s)};
        auto sequence=call.data.value("sequence",-1);
        if (sequence==s.sequence && sequence>0) return {200,snapshot(*p,s)};
        if (sequence!=s.sequence+1) return errorReply(409,"Обнови состояние сессии.");
        const bool driveInput=call.operation=="drive" && call.data.value("action",std::string())=="step";
        if (!driveInput && call.operation!="move") {
            if (s.touched-s.lastAction<150ms) return errorReply(429,"Подожди перед следующим действием.");
            s.lastAction=s.touched;
        }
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
            if (!canMove(*p,s)) return errorReply(403,"Ходьба недоступна.");
            const double dx=call.data.at("dx"), dy=call.data.at("dy");
            if (!(std::hypot(dx,dy)<=1.000001)) return errorReply(400,"Некорректное направление.");
            s.walkInput=Vector3(dx,dy,0);
            s.inputWorld=p->getVirtualWorld();
            s.inputInterior=p->getInterior();
            s.inputAt=s.touched;
        } else if (call.operation=="key") {
            if (!canKey(*p,s)) return errorReply(403,"Клавиши недоступны.");
            static const std::map<std::string,uint32_t> keys{
                {"Alt",1024},{"H",2},{"F",16},{"Y",1u<<16},{"N",2u<<16}
            };
            auto key=keys.find(call.data.at("key").get<std::string>());
            if (key==keys.end()) return errorReply(400,"Неизвестная клавиша.");
            if (s.pendingKey || s.releaseKey) return errorReply(429,"Клавиша ещё нажата.");
            s.pendingKey=key->second;
        } else if (call.operation=="drive") {
            if (!driveControls(*p,s)) return errorReply(403,"Управление транспортом недоступно.");
            const auto action=call.data.value("action",std::string());
            const bool passenger=action=="enter_passenger";
            if (action=="enter" || passenger) {
                auto* car=availableCar(*p,s,passenger);
                if (!car) return errorReply(403,"Нет доступной машины.");
                const auto carID=car->getID();
                NetworkBitStream bs; bs.writeUINT16(carID); bs.writeUINT8(passenger ? 1 : 0);
                s.driveExitOrdered=false;
                if (!receive(*p,EnterVehicle,bs) || s.driveExitOrdered) return errorReply(409,"Посадка отклонена.");
                // Recheck after the actual Pawn enter callback.
                car=availableCar(*p,s,passenger);
                if (!car || car->getID()!=carID) return errorReply(409,"Машина больше недоступна.");
                s.driveExitOrdered=false;
                s.seat=passenger ? freePassengerSeat(*car) : 0;
                s.vehicleID=carID;
                s.driveWorld=p->getVirtualWorld(); s.driveInterior=p->getInterior();
                s.steer=s.pedal=s.speed=0;
                s.walkInput=Vector3(0); s.walking=false;
                s.lastMove=s.touched;
                if (!(passenger ? sendPassenger(*p,s,*car) : sendDriver(*p,s,*car,car->getPosition(),car->getZAngle()))) {
                    // No retry with a different packet/vehicle or bypass of Pawn.
                    if (playing(*p)) s.vehicleID.reset();
                    else s.driveExitOrdered=true;
                    core_->logLn(LogLevel::Message,"[BastionIOS] Driver packet rejected.");
                    return errorReply(409,"Сервер отклонил пакет посадки.");
                }
                if (!currentCar(*p,s)) {
                    if (playing(*p)) s.vehicleID.reset();
                    else s.driveExitOrdered=true;
                    core_->logLn(LogLevel::Message,"[BastionIOS] Driver entry denied after callbacks: state=%d, exit=%d",
                        int(p->getState()),int(s.driveExitOrdered));
                    return errorReply(409,"Игровой мод не разрешил посадку.");
                }
            } else if (action=="step") {
                auto* car=currentCar(*p,s);
                if (!car || s.seat) return errorReply(403,"Ты не водитель машины.");
                const double dx=call.data.at("dx"), dy=call.data.at("dy");
                if (!(std::abs(dx)<=1 && std::abs(dy)<=1)) return errorReply(400,"Некорректный ввод.");
                s.steer=float(dx); s.pedal=float(dy);
                s.lastMove=s.touched;
            } else if (action=="exit") {
                auto* car=currentCar(*p,s);
                if (!car) return errorReply(403,"Ты не в машине.");
                const auto pos=car->getPosition();
                NetworkBitStream bs; bs.writeUINT16(car->getID());
                if (!receive(*p,ExitVehicle,bs)) return errorReply(409,"Выход отклонён.");
                s.driveExitOrdered=true;
                if (!s.position) s.position=pos;
                if (!sendOnFoot(*p,s)) return errorReply(409,"Сервер отклонил выход.");
                s.vehicleID.reset();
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
        if ((p.getState()==PlayerState_Driver || p.getState()==PlayerState_Passenger) && s.vehicleID) {
            if (auto* car=currentCar(p,s); car && !s.position && !s.driveExitOrdered) {
                if (s.seat) sendPassenger(p,s,*car);
                else sendDriver(p,s,*car,car->getPosition(),car->getZAngle());
                return;
            }
            // A rejected or server-cancelled driver session must not keep
            // sending vehicle packets. Retain the origin until on-foot sync
            // succeeds so the next tick can acknowledge an interrupted exit.
            s.driveExitOrdered=true;
            if (sendOnFoot(p,s)) s.vehicleID.reset();
            return;
        }
        if (!playing(p)) return;
        s.vehicleID.reset();
        sendOnFoot(p,s);
    }

    bool driveTick(IPlayer& p, Session& s, Clock::time_point now, Microseconds elapsed) {
        if (!s.vehicleID) return false;
        auto* car=currentCar(p,s);
        if (!car || !p.getControllable() || s.position || s.spawnOrdered ||
            p.getVirtualWorld()!=s.driveWorld || p.getInterior()!=s.driveInterior) {
            s.driveExitOrdered=true;
            s.speed=s.steer=s.pedal=0;
            sync(p,s,now,true);
            if (p.getState()!=PlayerState_Driver && p.getState()!=PlayerState_Passenger) s.vehicleID.reset();
            return true;
        }
        if (s.seat) {
            if (!sendPassenger(p,s,*car)) s.driveExitOrdered=true;
            s.lastSync=now;
            return true;
        }
        if (!driveControls(p,s) || now-s.lastMove>=380ms) s.steer=s.pedal=0;
        if (s.speed==0 && s.pedal==0) return false;
        const float dt=std::clamp(std::chrono::duration<float>(elapsed).count(),0.f,0.05f);
        if (dt==0) return true;
        const float targetSpeed=s.pedal*(s.pedal>=0 ? 20.f : 5.f);
        const float limit=(s.speed*s.pedal<0 || std::abs(targetSpeed)<std::abs(s.speed) ? 14.f : 6.f)*dt;
        s.speed+=std::clamp(targetSpeed-s.speed,-limit,limit);
        const float yaw=car->getZAngle()-s.steer*std::clamp(s.speed*8.f,-60.f,60.f)*dt;
        const float angle=yaw*0.017453293f;
        const auto from=car->getPosition();
        auto target=from+Vector3(-std::sin(angle),std::cos(angle),0)*s.speed*dt;
        for (const auto& sector:walkSectors_) {
            if (sector.world!=s.driveWorld || sector.interior!=s.driveInterior ||
                !sector.intersects(from.x,from.y,target.x,target.y,2.5)) continue;
            auto height=sector.vehicleHeight(from.x,from.y,from.z,target.x,target.y);
            if (!height) { target=from; s.speed=0; break; }
            target.z=*height;
        }
        if (!sendDriver(p,s,*car,target,target==from ? car->getZAngle() : yaw,(target-from)*(0.02f/dt)))
            s.driveExitOrdered=true;
        s.lastSync=now;
        return true;
    }

    bool walkTick(IPlayer& p, Session& s, Clock::time_point now, Microseconds elapsed) {
        const float dt=std::min(std::chrono::duration<float>(elapsed).count(),0.05f);
        if (!canMove(p,s) || now-s.inputAt>=380ms || s.inputWorld!=p.getVirtualWorld()
            || s.inputInterior!=p.getInterior()) s.walkInput=Vector3(0);
        if (glm::length(s.walkInput)>0 && dt>0) {
            const auto from=p.getPosition();
            auto target=from+s.walkInput*(3.0f*dt);
            bool pass=std::isfinite(target.x) && std::isfinite(target.y) && std::isfinite(target.z);
            for (const auto& sector:walkSectors_) {
                if (sector.world!=s.inputWorld || sector.interior!=s.inputInterior ||
                    !sector.intersects(from.x,from.y,target.x,target.y)) continue;
                auto height=sector.stepHeight(from.x,from.y,from.z,target.x,target.y);
                if (!height) { pass=false; break; }
                target.z=*height;
            }
            if (pass) {
                const float yaw=p.getRotation().ToEuler().z;
                const float desired=std::atan2(-s.walkInput.x,s.walkInput.y)*57.29578f;
                s.angle=yaw+std::clamp(std::remainder(desired-yaw,360.f),-540.f*dt,540.f*dt);
                s.position=target;
                s.walking=sendOnFoot(p,s,(target-from)*(0.02f/dt));
                if (!s.walking) s.walkInput=Vector3(0);
                s.lastSync=now;
                return true;
            }
            s.walkInput=Vector3(0);
        }
        if (!s.walking) return false;
        s.walking=false;
        sync(p,s,now,true);
        return true;
    }

    bool sendOnFoot(IPlayer& p, Session& s, Vector3 velocity=Vector3(0)) {
        // Idle sync acknowledges only the position, orientation and vitals assigned by the server.
        const Vector3 pos=s.position.value_or(p.getPosition());
        const GTAQuat rotation=s.angle ? GTAQuat(0,0,*s.angle) : p.getRotation();
        NetworkBitStream bs;
        bs.writeUINT16(0); bs.writeUINT16(glm::length(velocity)>0 ? 0xff80 : 0); bs.writeUINT16(uint16_t(s.syncKey)); bs.writeVEC3(pos);
        bs.writeVEC4(Vector4(rotation.q.w,rotation.q.x,rotation.q.y,rotation.q.z));
        auto byte=[](float n){return static_cast<uint8_t>(std::clamp(n,0.0f,255.0f));};
        bs.writeUINT8(byte(s.health.value_or(p.getHealth()))); bs.writeUINT8(byte(s.armour.value_or(p.getArmour())));
        bs.writeUINT8((p.getArmedWeapon() & 63) | ((s.syncKey>>16)<<6)); bs.writeUINT8(0);
        bs.writeVEC3(velocity); bs.writeVEC3(Vector3(0)); bs.writeUINT16(0); bs.writeUINT16(0); bs.writeUINT16(0);
        s.position.reset(); s.health.reset(); s.armour.reset(); s.angle.reset();
        return receive(p,OnFoot,bs,false);
    }

    void capture(Session& s, int id, Span<uint8_t> data) {
        if (id==SetPos || id==SetPosZ || id==RequestSpawn || id==Spectate || id==Dialog || id==15) s.walkInput=Vector3(0);
        if (id==Dialog) { ++s.revision; return; }
        if (s.vehicleID && (id==SetPos || id==SetPosZ)) s.driveExitOrdered=true;
        if (id==15 && s.vehicleID && data.data() && data.size() && data[0]==0) s.driveExitOrdered=true;
        if (id==71) { s.driveExitOrdered=true; return; } // RemovePlayerFromVehicle
        if (!data.data() || data.size()==0) return;
        NetworkBitStream bs(data.data(),unsigned((data.size()+7)/8),false);
        if (id==159 || id==24 || id==165) {
            uint16_t vehicle;
            if (!bs.readUINT16(vehicle)) return;
            if (id==159 && s.vehicleID==vehicle) {
                s.driveExitOrdered=true;
                Vector3 position;
                if (bs.readPosVEC3(position)) s.position=position;
            }
            if (id==165) {
                s.doorLocks.erase(vehicle);
                if (s.vehicleID==vehicle) s.driveExitOrdered=true;
            }
            if (id==24) {
                uint8_t ignored,doors;
                if (bs.readUINT8(ignored) && bs.readUINT8(ignored) && bs.readUINT8(ignored) && bs.readUINT8(doors))
                    s.doorLocks[vehicle]=doors==1;
            }
            return;
        }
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
    SemanticVersion componentVersion() const override { return {0,2,0,0}; }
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
        drivingEnabled_=std::string(setting("BASTION_IOS_DRIVE","1"))!="0";
        walkingEnabled_=std::string(setting("BASTION_IOS_WALK","1"))!="0";
        std::istringstream paths(setting("BASTION_IOS_WALK_SECTOR"));
        std::string path;
        while (std::getline(paths,path,';')) {
            auto sector=WalkSector::load(path.c_str());
            if (!sector) { drivingEnabled_=walkingEnabled_=false; core_->logLn(LogLevel::Warning,"[BastionIOS] Invalid walk sector."); break; }
            walkSectors_.push_back(std::move(*sector));
        }
        active_=true; core_->getEventDispatcher().addEventHandler(this);
        core_->logLn(LogLevel::Message,"[BastionIOS] Listening at %s:%d",addr,port);
    }
    void onTick(Microseconds elapsed,TimePoint) override {
        const auto now=Clock::now();
        for (auto it=sessions_.begin();it!=sessions_.end();) {
            int id=it->first; auto& s=it++->second;
            if (s.kicked || now-s.touched>idleTimeout) { drop(id,s.kicked?PeerDisconnectReason_Kicked:PeerDisconnectReason_Timeout); continue; }
            if (auto* p=core_->getPlayers().get(id)) {
                const bool keyTick=s.pendingKey || s.releaseKey;
                s.syncKey=s.pendingKey && canKey(*p,s) ? s.pendingKey : 0;
                s.pendingKey=0;
                s.releaseKey=s.syncKey!=0;
                if (!driveTick(*p,s,now,elapsed) && !walkTick(*p,s,now,elapsed)) sync(*p,s,now,keyTick);
                s.syncKey=0;
            }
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
        for (auto& entry : sessions_) {
            auto& session = entry.second;
            if (matchesBan(rule, session.address) || matchesBan(rule, session.joinAddress)) session.kicked = true;
        }
    }
    void unban(const BanEntry& b) override { temporaryBans_.erase(plain(b.address)); }
    void update() override {}
};
}
COMPONENT_ENTRY_POINT() { return new IOSNetwork(); }
