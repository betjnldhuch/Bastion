#include <strings.h>
#include <unordered_map>
#include <vector>

// Model-specific world materials. A dictionary can use a completely different
// cutout from another dictionary that has the same texture name. Keep these
// files out of the global name override and apply only while drawing the model.
static RwTexture* BastionFindTexture(const char* name);
struct BastionRoute {
    uint32_t modelKey;
    const char* original;
    const char* asset;
};
struct BastionChoice {
    const char* original;
    RwTexture* replacement;
};
using BastionChoices = std::vector<BastionChoice>;
static std::unordered_map<uint32_t, BastionChoices> s_bastionVariants;

static void BastionBindWorldVariants() {
    static const BastionRoute routes[] = {
#include "bastion_routes.inc"
    };
    s_bastionVariants.clear();
    for (const auto& route : routes) {
        RwTexture* replacement = BastionFindTexture(route.asset);
        if (replacement)
            s_bastionVariants[route.modelKey].push_back({route.original, replacement});
    }
}

class BastionWorldDraw {
    struct Saved { RpMaterial* mat; RwTexture* original; };
    std::vector<Saved> saved;
    const BastionChoices* choices = nullptr;
    static RpMaterial* Replace(RpMaterial* mat, void* user) {
        auto& draw = *static_cast<BastionWorldDraw*>(user);
        if (!mat || !mat->texture) return mat;
        for (const auto& item : *draw.choices) {
            if (strncasecmp(mat->texture->name, item.original, sizeof(mat->texture->name)) != 0)
                continue;
            draw.saved.push_back({mat, mat->texture});
            mat->texture = item.replacement;
            break;
        }
        return mat;
    }
    static RpAtomic* Visit(RpAtomic* atomic, void* user) {
        if (atomic && atomic->geometry)
            RpGeometryForAllMaterials(atomic->geometry, Replace, user);
        return atomic;
    }
public:
    BastionWorldDraw(const BastionWorldDraw&) = delete;
    BastionWorldDraw& operator=(const BastionWorldDraw&) = delete;
    explicit BastionWorldDraw(CEntityGTA* entity) {
        if (s_bastionVariants.empty() || !entity || !entity->m_pRwObject) return;
        const unsigned id = entity->m_nModelIndex;
        if (id >= CModelInfo::NUM_MODEL_INFOS) return;
        const auto* model = CModelInfo::GetModelInfo(id);
        if (!model) return;
        auto found = s_bastionVariants.find(model->m_nKey);
        if (found == s_bastionVariants.end()) return;
        choices = &found->second;
        auto* rw = reinterpret_cast<RwObject*>(entity->m_pRwObject);
        if (rw->type == 1) Visit(reinterpret_cast<RpAtomic*>(rw), this);
        else if (rw->type == 2)
            RpClumpForAllAtomics(reinterpret_cast<RpClump*>(rw), Visit, this);
    }
    ~BastionWorldDraw() {
        for (auto it = saved.rbegin(); it != saved.rend(); ++it)
            it->mat->texture = it->original;
    }
};
