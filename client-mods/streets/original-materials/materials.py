"""Draw original tiling materials from deterministic noise and masonry geometry."""
from pathlib import Path
import hashlib,json,re,sys,zipfile,zlib,struct
import argparse
from contextlib import ExitStack
import PIL
import numpy as np
from PIL import Image,ImageDraw
root=Path(__file__).resolve().parent
inventory=json.loads((root/'inventory.json').read_bytes())
repo=root.parents[1]/'tools'
sys.path.insert(0,str(repo))
import build_streets as encoder
from txdpatch import native as native_rgba
from cutout_alpha import refine_cutout_alpha
src=root/'png';src.mkdir(exist_ok=True)
encoder.SOURCE=src
recipes={
'brick':('brick','brickred','brickred2','brickgrey','bigbrick','ws_redbrickold','ws_oldredbrick','ws_palebrickwall1','tenwhitebrick64','tenbeigebrick64','ws_mixedbrick','hc_brickwall1','hc_brickwall2','sw_brick03','sw_brick04','sw_brick05','sw_wallbrick_01','sw_wallbrick_02','sw_wallbrick_03','sw_wallbrick_04','sw_wallbrick_06','sw_wallbrick_07'),
'plaster':('bluestucco1','brnstucco1','tanstucco1_la','ws_stucco_white_2','ws_stucco_red_1','ws_stucco_yello_1','yelloplaster1','ws_plasterwall1','ws_plasterwall2','plaster256i','ws_badplaster'),
'roof':tuple('shingles'+str(i) for i in range(1,7))+('des_shingles','shinglegrey_la','shingledblue_la'),
'asphalt':('ws_asphalt','ws_asphalt2','plaintarmac1'),
'cement':('concretemanky','concretenewb256','concretewall22_256','concrete_rough_256','sf_concrete1','dustyconcrete','sl_concretewall1','ws_rotten_concrete1','concretenew256','concrete_64hv','concrete02_64hv','concretewall21_256')}
recipes.update({
    'sheet': ('ws_corrugated1','ws_corrugated2','ws_corrugated3','corrugated2','corrugated5_64hv','bst_corrugated','corrugated02_red'),
    'gravel': ('gravelkb_128','gravelkb_128b','gravelkb2_128','ws_patchygravel','des_dirtgravel','desertgravel256','ws_traingravel','sw_traingravelb1','gravelground128','hiwaygravel1_256'),
    'timber': ('pierplanks02_128','pierplanks_128','floorboard256128'),
    'stone': ('ws_sandstone1','ws_sandstone2','ws_sandstone2b','ws_sandstone128','sandstone2_128'),
    'sand': ('sw_sand','ws_wetsand','ws_drysand','sandnew_law','des_ripplsand','sandgrnd128','sand256','whitesand_256'),
    'soil': ('des_dirt1','des_dirt2','sw_dirt01','bow_church_dirt','ws_rshaul_dirt','ws_baseballdirt','dirtkb_64hv','dirt64b','dirt64b2','sl_sfndirt01','cw2_mountdirt','desmud','ryder_mud','mudyforest256'),
    'lawn': ('yardgrass1','grassgrn256','desgreengrass','sfn_grass1','grass_128hv','grass_lawn_128hv','sw_grass01','sw_grass01a','bow_church_grass_gen','bow_church_grass_alt','golf_greengrass','golf_heavygrass','grassdeep256','grassdeep1','grassdeep2','grasslong256'),
    'dry_lawn': ('grassdry_128hv','grass_dry_64hv','desgrassbrn','grassdead1','grassdeadbrn256','grasstype4_staw'),
    'outcrop': ('rocktb128','sfn_rock2','cs_rockdetail2','cw2_mountrock','rocktbrn128','rocktq128','rock_country128','rock1b_128','rock1_128','larock256','sfe_rock1','sfe_rock2','sfe_rock3','tislndrock01_128','tislndrock02_128','greyrockbig','des_yelrock','des_redrock1','des_redrock2','sm_rock2_desert','cst_rock_coast_sfw'),
})
from industrial import draw_surface
from streetscape import draw_street
from facades import draw_facade
from prop_finish import draw_livery
prop_slots=json.loads((root/'prop-slots.json').read_bytes())
if prop_slots.keys() & inventory.keys():
    raise ValueError('Shared map and prop material requires explicit reconciliation')
inventory.update(prop_slots)
recipes['prop_livery']=tuple(prop_slots)
from flooring import draw_floor
floor_specs=json.loads((root/'floor-specs.json').read_bytes())
for name,spec in floor_specs.items():
    recipes.setdefault('floor_'+spec['finish'],[]).append(name)
facade_specs=json.loads((root/'facade-specs.json').read_bytes())
for name,spec in facade_specs.items():
    recipes.setdefault(spec['type'],[]).append(name)
street_specs=json.loads((root/'street-specs.json').read_bytes())
for name,spec in street_specs.items():
    recipes.setdefault(spec['type'],[]).append(name)
from roofing import render_roof
roof_specs=json.loads((root/'roof-specs.json').read_bytes())
roof_master={}
for name,spec in roof_specs.items():
    for key in [name,*spec['lod']]:
        roof_master[key]=name
        recipes.setdefault(spec['type'],[]).append(key)
surface_specs=json.loads((root/'surface-specs.json').read_bytes())
for name,(family,_,_) in surface_specs.items():
    recipes.setdefault(family,[]).append(name)

from plant_surfaces import draw_plant
plant_specs = json.loads((root/"plant-specs.json").read_bytes())
for key, spec in plant_specs.items():
    recipes.setdefault("plant_"+spec["finish"], []).append(key)

from glazing import draw_glazing
window_specs = json.loads((root/"window-specs.json").read_bytes())
recipes["glazing"] = tuple(window_specs)

from interior_finishes import draw_interior
interior_specs = json.loads((root/"interior-specs.json").read_bytes())
for key, spec in interior_specs.items():
    recipes.setdefault("interior_"+spec["finish"], []).append(key)

from road_network import draw_road_network
network_specs = json.loads((root/'road-network.json').read_bytes())
for key, spec in network_specs.items():
    recipes.setdefault('road_'+spec['finish'], []).append(key)

from city_fronts import render_front
city_fronts=json.loads((root/'city-facades.json').read_bytes())
recipes['city_facades']=tuple(city_fronts)

from urban_roofs import render_urban_roof
urban_roofs=json.loads((root/'urban-roofs.json').read_bytes())
recipes['urban_roofs']=tuple(urban_roofs)

from city_doors import draw_city_door
city_door_specs=json.loads((root/'door-specs.json').read_bytes())
recipes['city_doors']=tuple(city_door_specs)

from city_floors import paint_floor
city_floors_specs=json.loads((root/'city-floors.json').read_bytes())
recipes['city_floors']=tuple(city_floors_specs)

from city_transit import paint_transit
city_transit_specs=json.loads((root/'transit-specs.json').read_bytes())
recipes['city_transit']=tuple(city_transit_specs)

from city_piers import paint_pier
pier_specs=json.loads((root/'pier-specs.json').read_bytes())
recipes['waterfront']=tuple(pier_specs)
recipes['pier_paintings']=('sanpiz3','sanpiz5')
recipes['carved_rock']=('tislndskullrock_256',)
recipes['original_billboard']=('sunbillb02',*json.loads((root/'poster-prompts.json').read_bytes()))

from city_lighting import paint_light
city_light_specs=json.loads((root/'lighting-specs.json').read_bytes())
recipes['city_lighting']=tuple(city_light_specs)

from city_fabrics import paint_fabric
city_fabrics_specs=json.loads((root/'fabric-specs.json').read_bytes())
recipes['city_fabrics']=tuple(city_fabrics_specs)

from quarries import paint_quarry
quarries_specs=json.loads((root/'quarry-specs.json').read_bytes())
recipes['quarries']=tuple(quarries_specs)

from metalwork import render_metal
metalwork_specs=json.loads((root/'metalwork-specs.json').read_bytes())
recipes['metalwork']=tuple(metalwork_specs)

from city_tanks import render_tank
city_tanks_specs=json.loads((root/'tank-specs.json').read_bytes())
recipes['city_tanks']=tuple(city_tanks_specs)

from sports import paint_sport
sports_specs=json.loads((root/'sport-specs.json').read_bytes())
recipes['sports']=tuple(sports_specs)

from city_gardens import draw_garden
city_gardens_specs=json.loads((root/'garden-specs.json').read_bytes())
recipes['city_gardens']=tuple(city_gardens_specs)

from city_vents import draw_vent
city_vents_specs=json.loads((root/'vent-specs.json').read_bytes())
recipes['city_vents']=tuple(city_vents_specs)

from warehouse_cases import draw_case
warehouse_cases_specs=json.loads((root/'case-specs.json').read_bytes())
recipes['warehouse_cases']=tuple(warehouse_cases_specs)

from shop_shades import draw_shade
shop_shades_specs=json.loads((root/'shade-specs.json').read_bytes())
recipes['shop_shades']=tuple(shop_shades_specs)

from shared_surfaces import draw_shared
shared_surfaces_specs=json.loads((root/'shared-specs.json').read_bytes())
recipes['shared_surfaces']=tuple(shared_surfaces_specs)

from bridge_works import draw_bridge
bridge_works_specs=json.loads((root/'bridge-specs.json').read_bytes())
recipes['bridge_works']=tuple(bridge_works_specs)

from port_fittings import draw_port
port_fittings_specs=json.loads((root/'port-specs.json').read_bytes())
recipes['port_fittings']=tuple(port_fittings_specs)

from city_equipment import draw_equipment
city_equipment_specs=json.loads((root/'equipment-specs.json').read_bytes())
recipes['city_equipment']=tuple(city_equipment_specs)

from street_kiosks import draw_kiosk
street_kiosks_specs=json.loads((root/'kiosk-specs.json').read_bytes())
recipes['street_kiosks']=tuple(street_kiosks_specs)

from traffic_fixtures import draw_traffic
traffic_fixtures_specs=json.loads((root/'traffic-specs.json').read_bytes())
recipes['traffic_fixtures']=tuple(traffic_fixtures_specs)

from salvage_yard import draw_yard
salvage_yard_specs=json.loads((root/'yard-specs.json').read_bytes())
recipes['salvage_yard']=tuple(salvage_yard_specs)

from city_kitchens import draw_kitchen
city_kitchens_specs=json.loads((root/'kitchen-specs.json').read_bytes())
recipes['city_kitchens']=tuple(city_kitchens_specs)

from site_notices import draw_notice
site_notices_specs=json.loads((root/'notice-specs.json').read_bytes())
recipes['site_notices']=tuple(site_notices_specs)

from pool_materials import draw_pool
pool_materials_specs=json.loads((root/'pool-specs.json').read_bytes())
recipes['pool_materials']=tuple(pool_materials_specs)

from city_venues import draw_venue
city_venues_specs=json.loads((root/'venue-specs.json').read_bytes())
recipes['city_venues']=tuple(city_venues_specs)

from roof_decks import draw_deck
roof_decks_specs=json.loads((root/'deck-specs.json').read_bytes())
recipes['roof_decks']=tuple(roof_decks_specs)

from victorian_houses import draw_victorian
victorian_houses_specs=json.loads((root/'victorian-specs.json').read_bytes())
recipes['victorian_houses']=tuple(victorian_houses_specs)

from marine_fittings import draw_marine
marine_fittings_specs=json.loads((root/'marine-specs.json').read_bytes())
recipes['marine_fittings']=tuple(marine_fittings_specs)

from fremont_trim import draw_fremont
fremont_trim_specs=json.loads((root/'fremont-specs.json').read_bytes())
recipes['fremont_trim']=tuple(fremont_trim_specs)

from east_blocks import draw_block
east_blocks_specs=json.loads((root/'east-block-specs.json').read_bytes())
recipes['east_blocks']=tuple(east_blocks_specs)

from boardwalk_fronts import draw_boardwalk
boardwalk_fronts_specs=json.loads((root/'boardwalk-specs.json').read_bytes())
recipes['boardwalk_fronts']=tuple(boardwalk_fronts_specs)

from depot_shops import draw_depot
depot_shops_specs=json.loads((root/'depot-specs.json').read_bytes())
recipes['depot_shops']=tuple(depot_shops_specs)

from civic_placards import KEYS as civic_keys, draw_placard
recipes['civic_placards'] = civic_keys
from service_surfaces import KEYS as service_keys, draw_service
recipes['service_surfaces'] = service_keys

from distant_roads import draw_road as draw_distant_road
distant_road_specs=json.loads((root/'distant-roads.json').read_bytes())
recipes['distant_roads']=tuple(distant_road_specs)

from distant_housing import draw_housing
distant_housing_specs=json.loads((root/'housing-distance.json').read_bytes())
recipes['distant_housing']=tuple(distant_housing_specs)

from freight import draw_freight
freight_specs = json.loads((root/'freight-specs.json').read_bytes())
for key, spec in freight_specs.items():
    recipes.setdefault('freight_'+spec['finish'], []).append(key)

from utility_surfaces import draw_utility
utility_specs = json.loads((root/"utility-specs.json").read_bytes())
for key, spec in utility_specs.items():
    recipes.setdefault("utility_"+spec["finish"], []).append(key)

from elevations import draw_elevation
elevation_specs = json.loads((root/"elevation-specs.json").read_bytes())
recipes["window_bay"] = tuple(elevation_specs)

cutout_masks = json.loads((root/'cutout-masks.json').read_bytes())
display_prompts=json.loads((root/'display-window-prompts.json').read_bytes())
recipes['display_windows']=tuple(display_prompts)
recipes['airport_art']=tuple(json.loads((root/'airport-art.json').read_bytes()))
world_assets=json.loads((root/'bastion-world-assets.json').read_bytes())
recipes['city_concrete']=tuple(json.loads((root/'city-concrete.json').read_bytes()))
recipes['road_structures']=tuple(json.loads((root/'road-structures.json').read_bytes()))
recipes['city_landmarks']=tuple(json.loads((root/'city-landmarks.json').read_bytes()))
recipes['civic_exteriors']=tuple(json.loads((root/'civic-exteriors.json').read_bytes()))
recipes['motel_frontages']=tuple(json.loads((root/'motel-frontages.json').read_bytes()))
recipes['hotel_architecture']=tuple(json.loads((root/'hotel-architecture.json').read_bytes()))
recipes['resort_details']=tuple(json.loads((root/'resort-details.json').read_bytes()))
recipes['dining_frontages']=tuple(json.loads((root/'dining-frontages.json').read_bytes()))
recipes['campus_cafes']=tuple(json.loads((root/'campus-cafes.json').read_bytes()))
recipes['tideglass_wharf']=tuple(json.loads((root/'tideglass-wharf.json').read_bytes()))
recipes['wharf_fittings']=tuple(json.loads((root/'wharf-fittings.json').read_bytes()))
recipes['pavement_edges']=tuple(json.loads((root/'pavement-edges.json').read_bytes()))
recipes['record_shops']=tuple(json.loads((root/'record-shops.json').read_bytes()))
recipes['florist_fronts']=tuple(json.loads((root/'florist-fronts.json').read_bytes()))
recipes['print_props']=tuple(json.loads((root/'print-props.json').read_bytes()))
recipes['ferry_hall']=tuple(json.loads((root/'ferry-hall.json').read_bytes()))
recipes['harbor_surfaces']=tuple(json.loads((root/'shared-surfaces.json').read_bytes()))
recipes['uptown_windows']=tuple(json.loads((root/'uptown-windows.json').read_bytes()))
recipes['airfield_distance']=tuple(json.loads((root/'airfield-distance.json').read_bytes()))
recipes['hotel_distant_panels']=tuple(json.loads((root/'hotel-distant-panels.json').read_bytes()))
recipes['vegas_arcades']=tuple(json.loads((root/'vegas-arcades.json').read_bytes()))
recipes['lombard_facades']=tuple(json.loads((root/'lombard-facades.json').read_bytes()))
recipes['retail_courts']=tuple(json.loads((root/'retail-courts.json').read_bytes()))
recipes['theater_blocks']=tuple(json.loads((root/'theater-blocks.json').read_bytes()))
recipes['lowrise_distance']=tuple(json.loads((root/'lowrise-distance.json').read_bytes()))
recipes['world_opaque']=tuple(world_assets['opaque'])
recipes['world_cutout']=tuple(world_assets['masks'])
recipes['parking_areas']=tuple(json.loads((root/'parking-areas.json').read_bytes()))
recipes['pedestrian_streets']=tuple(json.loads((root/'pedestrian-streets.json').read_bytes())['keys'])
recipes['roof_landmarks']=tuple(json.loads((root/'roof-landmarks.json').read_bytes()))
recipes['city_ground']=tuple(json.loads((root/'city-ground.json').read_bytes())['keys'])
recipes['industrial_blocks']=tuple(json.loads((root/'industrial-blocks.json').read_bytes())['keys'])
recipes['suburban_housing']=tuple(json.loads((root/'suburban-housing.json').read_bytes()))
recipes['outdoor_posters']=tuple(json.loads((root/'outdoor-posters.json').read_bytes())['keys'])
recipes['rail_network']=tuple(json.loads((root/'rail-network.json').read_bytes()))
recipes['city_junction']=tuple(json.loads((root/'city-junctions.json').read_bytes()))
recipes['terminal_structure']=tuple(json.loads((root/'terminal-structures.json').read_bytes())['keys'])
recipes['airport_finish']=tuple(json.loads((root/'airport-finishes.json').read_bytes()))
recipes['airport_wayfinding']=tuple(json.loads((root/'airport-wayfinding.json').read_bytes()))
recipes['hotel_facade_art']=tuple(json.loads((root/'hotel-facade-art.json').read_bytes())['keys'])
recipes['city_sign_art']=tuple(json.loads((root/'city-sign-art.json').read_bytes())['keys'])
recipes['plant_cutout'] = tuple(cutout_masks)
recipes['palm_bark'] = tuple(json.loads((root/'palm-bark-prompts.json').read_bytes()))
mesh_masks = json.loads((root/'open-mesh-masks.json').read_bytes())
recipes['metal_mesh'] = tuple(mesh_masks)
native_masks = {**cutout_masks, **mesh_masks, **world_assets['masks']}
for key, masks in cutout_masks.items():
    for name, dictionary, *_ in inventory[key]:
        encoder.MASK_NAMES[name] = next((mask for mask in masks.values() if mask), name)

from fence_mesh import draw_wire
recipes["wire_mesh"] = ("wirefence",)
encoder.MASK_NAMES["wirefence"] = "wirefence"

from workshop import draw_workshop
workshop_specs = json.loads((root/"workshop-specs.json").read_bytes())
for key, spec in workshop_specs.items():
    recipes.setdefault("workshop_"+spec["finish"], []).append(key)

from terrain import draw_ground
terrain_specs = json.loads((root/"terrain-specs.json").read_bytes())
for key, spec in terrain_specs.items():
    recipes.setdefault("terrain_"+spec["finish"], []).append(key)

from garage_finishes import draw_door
garages = json.loads((root/"garage-specs.json").read_bytes())
recipes["garage_door"] = tuple(garages)

street_expansion = json.loads((root/'street-expansion.json').read_bytes())
recipes['existing_street_art'] = tuple(street_expansion)

def make(n,f,w,h):
    if f=='city_facades':
        return render_front(n,city_fronts[n],w,h)
    if f == 'existing_street_art':
        with Image.open(root.parent/'src'/street_expansion[n]) as source:
            image = source.convert('RGB')
            image.thumbnail((w,h), Image.Resampling.LANCZOS)
            return image
    if f in batch_families or f in ('plant_cutout', 'lowrise_distance', 'theater_blocks', 'retail_courts', 'lombard_facades', 'vegas_arcades', 'hotel_distant_panels', 'airfield_distance', 'uptown_windows', 'harbor_surfaces', 'ferry_hall', 'print_props', 'florist_fronts', 'record_shops', 'pavement_edges', 'wharf_fittings', 'tideglass_wharf', 'campus_cafes', 'dining_frontages', 'resort_details', 'hotel_architecture', 'motel_frontages', 'civic_exteriors', 'city_landmarks', 'road_structures', 'city_concrete', 'metal_mesh', 'palm_bark', 'display_windows', 'city_sign_art', 'hotel_facade_art', 'airport_art', 'airport_wayfinding', 'airport_finish', 'terminal_structure', 'city_junction', 'rail_network', 'outdoor_posters', 'suburban_housing', 'industrial_blocks', 'city_ground', 'roof_landmarks', 'world_opaque', 'world_cutout', 'pedestrian_streets', 'parking_areas'):
        with Image.open(src/(n+'.png')) as image:
            return image.copy()
    if f == "wire_mesh":
        return draw_wire(w,h)
    if f == "garage_door":
        return draw_door(garages[n], w, h)
    if n in roof_master:
        n=roof_master[n]
    seed=int.from_bytes(hashlib.sha256(n.encode()).digest()[:8],'little')
    r=np.random.default_rng(seed); y,x=np.mgrid[:h,:w]
    def noise(scale):
        grid=r.uniform(-1,1,(scale,scale));u=x*scale/w;v=y*scale/h
        i=u.astype(int);j=v.astype(int);a=u-i;b=v-j
        a=a*a*(3-2*a);b=b*b*(3-2*b)
        return (grid[j,i]*(1-a)+grid[j,(i+1)%scale]*a)*(1-b)+(grid[(j+1)%scale,i]*(1-a)+grid[(j+1)%scale,(i+1)%scale]*a)*b
    fine=r.normal(0,1,(h,w));broad=noise(4);grain=noise(32)
    if n in plant_specs:
        return draw_plant(plant_specs[n],w,h,r)
    if n in window_specs:
        return draw_glazing(window_specs[n],x/w,y/h,r,noise,fine)
    if n in interior_specs:
        return draw_interior(interior_specs[n],x/w,y/h,r,noise,fine)
    if n in network_specs:
        return draw_road_network(network_specs[n],x/w,y/h,r,noise,fine,root.parent/'src')
    if n in urban_roofs:
        return render_urban_roof(n,urban_roofs[n],x/w,y/h,r,noise,fine)
    if n in city_door_specs:
        return draw_city_door(city_door_specs[n],x/w,y/h,r,noise,fine)
    if n in city_floors_specs:
        return paint_floor(n,city_floors_specs[n],x/w,y/h,r,noise,fine)
    if n in city_transit_specs:
        return paint_transit(n,city_transit_specs[n],x/w,y/h,r,noise,fine)
    if n in pier_specs:
        return paint_pier(n,pier_specs[n],x/w,y/h,r,noise,fine)
    if f in ('original_billboard','carved_rock','pier_paintings'):
        with Image.open(src/(n+'.png')) as art:
            return art.copy()
    if n in city_light_specs:
        return paint_light(n,city_light_specs[n],x/w,y/h,r,noise,fine)
    if n in city_fabrics_specs:
        return paint_fabric(n,city_fabrics_specs[n],x/w,y/h,r,noise,fine)
    if n in quarries_specs:
        return paint_quarry(n,quarries_specs[n],x/w,y/h,r,noise,fine)
    if n in metalwork_specs:
        return render_metal(n,metalwork_specs[n],x/w,y/h,r,noise,fine)
    if n in city_tanks_specs:
        return render_tank(n,city_tanks_specs[n],x/w,y/h,r,noise,fine)
    if n in sports_specs:
        return paint_sport(n,sports_specs[n],x/w,y/h,r,noise,fine)
    if n in city_gardens_specs:
        return draw_garden(n,city_gardens_specs[n],x/w,y/h,r,noise,fine,root.parent/'src')
    if n in city_vents_specs:
        return draw_vent(n,city_vents_specs[n],x/w,y/h,r,noise,fine)
    if n in warehouse_cases_specs:
        return draw_case(n,warehouse_cases_specs[n],x/w,y/h,r,noise,fine)
    if n in shop_shades_specs:
        return draw_shade(n,shop_shades_specs[n],x/w,y/h,r,noise,fine)
    if n in shared_surfaces_specs:
        return draw_shared(n,shared_surfaces_specs[n],x/w,y/h,r,noise,fine)
    if n in bridge_works_specs:
        return draw_bridge(n,bridge_works_specs[n],x/w,y/h,r,noise,fine)
    if n in port_fittings_specs:
        return draw_port(n,port_fittings_specs[n],x/w,y/h,r,noise,fine)
    if n in city_equipment_specs:
        return draw_equipment(n,city_equipment_specs[n],x/w,y/h,r,noise,fine)
    if n in street_kiosks_specs:
        return draw_kiosk(n,street_kiosks_specs[n],x/w,y/h,r,noise,fine)
    if n in traffic_fixtures_specs:
        return draw_traffic(n,traffic_fixtures_specs[n],x/w,y/h,r,noise,fine)
    if n in salvage_yard_specs:
        return draw_yard(n,salvage_yard_specs[n],x/w,y/h,r,noise,fine)
    if n in city_kitchens_specs:
        return draw_kitchen(n,city_kitchens_specs[n],x/w,y/h,r,noise,fine)
    if n in site_notices_specs:
        return draw_notice(n,site_notices_specs[n],x/w,y/h,r,noise,fine)
    if n in pool_materials_specs:
        return draw_pool(n,pool_materials_specs[n],x/w,y/h,r,noise,fine)
    if n in city_venues_specs:
        return draw_venue(n,city_venues_specs[n],x/w,y/h,r,noise,fine)
    if n in roof_decks_specs:
        return draw_deck(n,roof_decks_specs[n],x/w,y/h,r,noise,fine)
    if n in victorian_houses_specs:
        return draw_victorian(n,victorian_houses_specs[n],x/w,y/h,r,noise,fine)
    if n in marine_fittings_specs:
        return draw_marine(n,marine_fittings_specs[n],x/w,y/h,r,noise,fine)
    if n in fremont_trim_specs:
        return draw_fremont(n,fremont_trim_specs[n],x/w,y/h,r,noise,fine)
    if n in east_blocks_specs:
        return draw_block(n,east_blocks_specs[n],x/w,y/h,r,noise,fine)
    if n in boardwalk_fronts_specs:
        return draw_boardwalk(n,boardwalk_fronts_specs[n],x/w,y/h,r,noise,fine)
    if n in depot_shops_specs:
        return draw_depot(n,depot_shops_specs[n],x/w,y/h,r,noise,fine)
    if f == 'civic_placards':
        return draw_placard(n,w,h)
    if f == 'service_surfaces':
        return draw_service(n,x/w,y/h,r,noise,fine)
    if f=='distant_roads':
        return draw_distant_road(n,distant_road_specs[n],w//4,h//4)
    if f=='distant_housing':
        return draw_housing(n,distant_housing_specs[n],w//4,h//4)
    if n in freight_specs:
        return draw_freight(freight_specs[n],x/w,y/h,r,noise,fine)
    if n in utility_specs:
        return draw_utility(utility_specs[n],x/w,y/h,noise,fine)
    if n in elevation_specs:
        return draw_elevation(elevation_specs[n],x/w,y/h,r,noise,fine)
    if n in workshop_specs:
        return draw_workshop(workshop_specs[n],x/w,y/h,r,noise,fine)
    if n in terrain_specs:
        return draw_ground(terrain_specs[n],x/w,y/h,r,noise,fine)
    if n in prop_slots:
        return draw_livery(x/w,y/h,r,broad,grain,fine)
    if n in facade_specs:
        return draw_facade(facade_specs[n],x/w,y/h,r,noise,fine)
    if n in floor_specs:
        return draw_floor(n,floor_specs[n],x/w,y/h,r,noise,fine)
    if n in street_specs:
        return draw_street(street_specs[n],x/w,y/h,r,noise,fine)
    if n in roof_specs:
        return render_roof(n,roof_specs[n],x/w,y/h,r,noise,fine)
    if n in surface_specs:
        return draw_surface(n, surface_specs[n], x/w, y/h, r, noise, fine)
    base={'brick':[151,87,65],'roof':[86,77,70],'asphalt':[94,94,91],'cement':[154,152,144],'plaster':[188,177,153],
          'sheet':[128,132,130] if 'red' not in n else [150,80,66],'gravel':[123,118,106],
          'timber':[131,105,78],'stone':[191,161,119],'sand':[202,184,146],'soil':[136,108,78],
          'lawn':[94,110,61],'dry_lawn':[144,133,83],'outcrop':[132,126,112]}[f]
    if n=='ws_wetsand':base=[144,131,110]
    if 'mud' in n:base=[100,83,65]
    if 'deep' in n or 'heavygrass' in n:base=[73,92,57]
    if 'redrock' in n:base=[171,96,66]
    for word,col in [('grey',[135,135,130]),('beige',[180,157,123]),('white',[205,201,187]),('pale',[182,158,132]),('blue',[102,142,161]),('yell',[202,172,102]),('stucco_red',[166,97,77]),('brnstucco',[155,125,98])]:
        if word in n:base=col;break
    val=7*broad+4*grain+fine*(5 if f=='asphalt' else 2.8)
    if f=='sand':
        phase=2*np.pi*(12*y/h+2*x/w+.22*noise(4))
        val+=3*fine+(8 if 'rippl' in n else 2)*np.sin(phase)
    if f=='soil':
        val+=11*noise(9)+15*noise(75)+np.where(fine>1.85,16,0)
    if f=='outcrop':
        phase=2*np.pi*(6*y/h+2*x/w+.62*noise(4)+.08*noise(16))
        fissures=np.exp(-np.square(np.sin(phase)/.12))
        val+=13*noise(9)+9*noise(48)+8*np.cos(phase)-20*fissures
    if f in ('lawn','dry_lawn'):
        ground=np.asarray(base)+ (val+10*noise(10))[...,None]
        im=Image.fromarray(np.uint8(np.clip(ground,0,255)))
        draw=ImageDraw.Draw(im)
        for _ in range(w*h//11):
            px=int(r.integers(w));py=int(r.integers(h))
            length=int(r.integers(2,8 if 'long' in n else 6))
            dx=int(r.integers(-length,length+1));dy=int(r.integers(-length,length+1))
            tone=r.normal(2,14)+val[py,px]
            color=tuple(np.clip(np.asarray(base)+tone+[2,3,-3],0,255).astype(int))
            for ox in ([0,w] if px+dx<0 else [0,-w] if px+dx>=w else [0]):
                for oy in ([0,h] if py+dy<0 else [0,-h] if py+dy>=h else [0]):
                    draw.line((px+ox,py+oy,px+ox+dx,py+oy+dy),fill=color)
        return im
    if f=='sheet':
        val+=18*np.cos(2*np.pi*16*x/w)+5*np.cos(2*np.pi*32*x/w)+3*noise(65)
    if f=='gravel':
        val+=22*noise(72)+13*noise(108)+6*fine
    if f=='timber':
        row=np.floor(8*y/h).astype(int)
        val+=r.uniform(-11,11,8)[row]+8*np.sin(2*np.pi*(48*y/h+.55*noise(5))) - 40*np.exp(-((8*y/h-row)/.035)**2)
    if f=='stone':
        val+=8*np.sin(2*np.pi*(11*y/h+.35*noise(5)))+7*noise(16)
    if f in ('brick','roof'):
        rows=8 if f=='brick' else 10;cols=4 if f=='brick' else 6
        v=(y/h*rows+.009*grain)%rows;j=v.astype(int)
        u=(x/w*cols+.5*(j%2)+.007*grain)%cols;i=u.astype(int)
        dv=np.minimum(v-j,1-v+j);du=np.minimum(u-i,1-u+i)
        edge=np.minimum(dv,du*2); variation=r.uniform(-13,13,(rows,cols))[j,i]
        rgb=np.array(base)+ (val+variation)[...,None]
        joint=np.clip((.057-edge)/.034,0,1)[...,None]
        mix=np.array([146,137,119] if f=='brick' else [43,41,39])+(.55*val)[...,None]
        rgb=rgb*(1-joint)+mix*joint
    else:
        val+=np.where(fine>1.55,16,0) if f=='asphalt' else 3*noise(12)
        rgb=np.array(base)+val[...,None]
    return Image.fromarray(np.uint8(np.clip(rgb,0,255)))
entries=[];swatches=[]
parser=argparse.ArgumentParser()
parser.add_argument('--from-png',action='store_true',help='Use existing source PNGs; draw missing materials.')
from_png=parser.parse_args().from_png
aliases=json.loads((root/'material-aliases.json').read_bytes())
# Full-detail copies follow their source family so freshly drawn art is available.
matched_layouts = json.loads((root/'matched-layouts.json').read_bytes())
recipes['matched_layout'] = tuple(matched_layouts)
recipes['lod']=sorted(aliases)
# Each new opaque batch declares its inventory keys in one manifest.
batch_manifests = sorted((root / 'batches').glob('*.json'))
# UV coordinates are normalized. These opaque materials have the same
# layout at multiple aspect ratios. Android has one lookup per name.
source_aspects = {'block': 1, 'block2_high': 1, 'dirty01': 0.5,
                  'des_motelsigns3': 0.5, 'des_motelwall5': 2}
batch_families = set()
claimed = {key for keys in recipes.values() for key in keys}
for manifest in batch_manifests:
    family = manifest.stem
    keys = json.loads(manifest.read_bytes())
    if family in recipes or not isinstance(keys, list) or not keys:
        raise ValueError(f'Invalid batch: {manifest.name}')
    for key in keys:
        if not isinstance(key, str) or key in claimed or key not in inventory:
            raise ValueError(f'{manifest.name}: unknown or duplicate material {key!r}')
        slots = inventory[key]
        with Image.open(src / (key + '.png')) as image:
            if (image.format != 'PNG' or image.mode != 'RGB' or 'transparency' in image.info or not slots
                    or any(alpha for _, _, _, _, alpha in slots)
                    or any(image.width / image.height != source_aspects.get(key, w / h)
                           for _, _, w, h, _ in slots)):
                raise ValueError(f'{manifest.name}: incompatible opaque PNG for {key}')
        claimed.add(key)
    batch_families.add(family)
    recipes[family] = keys
archive=root/'Bastion-original-materials.zip'
pending=archive.with_suffix('.zip.pending')
stamp=hashlib.sha256()
# Cache only the encoder contract. Recipe changes are already keyed by exact PNG bytes.
stamp.update(b'BTX1-RGBA-Lanczos256-zlib9;PC-street-native-v1')
stamp.update(json.dumps(encoder.MASK_NAMES,sort_keys=True).encode())
stamp.update(json.dumps(cutout_masks,sort_keys=True).encode())
for module in (root/'cutout_alpha.py',repo/'build_streets.py',repo/'txdpatch.py'):
    stamp.update(module.read_bytes())
stamp.update(PIL.__version__.encode())
signature=stamp.hexdigest().encode()
# Metal meshes always use DXT5. Dictionary-specific mask names are patched
# for each output slot, including payloads read from the previous bundle.
for key, masks in {**mesh_masks, **world_assets['masks']}.items():
    for name, dictionary, *_ in inventory[key]:
        encoder.MASK_NAMES[name] = next((value for value in masks.values() if value), name)
opacity = json.loads((root/'opacity-ranges.json').read_bytes())


def adjust_opacity(image, limits):
    channel = image.getchannel('A')
    low, high = channel.getextrema()
    floor, peak = limits
    if not 0 <= floor < peak <= 255 or low == high:
        raise ValueError(f'Invalid opacity mapping: {(low, high)} to {limits}')
    if (low, high) == (floor, peak):
        return image
    adjusted = image.copy()
    adjusted.putalpha(channel.point([
        round(floor + (value - low) * (peak - floor) / (high - low))
        for value in range(256)
    ]))
    return adjusted


def mobile_opacity(image, limits):
    mobile = image.copy()
    mobile.thumbnail((256, 256), Image.Resampling.LANCZOS)
    mobile = adjust_opacity(mobile, limits)
    body = zlib.compress(mobile.tobytes(), 9)
    return struct.pack('<4sIII', b'BTX1', *mobile.size, len(body)) + body


reused=0
with ExitStack() as stack:
    previous=None
    if from_png and archive.exists():
        old=stack.enter_context(zipfile.ZipFile(archive))
        if 'source/encoder.sha256' in old.namelist() and old.read('source/encoder.sha256')==signature:
            previous=old
    z=stack.enter_context(zipfile.ZipFile(pending,'w',zipfile.ZIP_DEFLATED,compresslevel=3))
    for family,keys in recipes.items():
        for key in keys:
            slots=inventory.get(key,[])
            alpha = family in ('wire_mesh','plant_cutout','metal_mesh','world_cutout')
            if not slots or any(bool(t[4]) != alpha for t in slots):continue
            ratios={round(t[2]/t[3],5) for t in slots}
            if key in source_aspects:
                if source_aspects[key] not in ratios or not ratios <= {0.5, 1, 2}:
                    raise ValueError(f'Unexpected aspect ratios for {key}: {ratios}')
                ratios = {source_aspects[key]}
            if key == 'rooftiles1':
                assert ratios == {1,2}
                ratios = {2}
            if len(ratios)!=1:continue
            ratio=next(iter(ratios));w=int(512*min(1,ratio));h=int(512*min(1,1/ratio))
            path=src/(key+'.png')
            parent=aliases.get(key,roof_master.get(key,key))
            if key in matched_layouts:
                with Image.open(src/(matched_layouts[key]+'.png')) as master:
                    im=master.copy()
                assert im.width*h==im.height*w
                im.save(path)
            elif parent!=key:
                with Image.open(src/(parent+'.png')) as master:
                    im=master.copy()
                im.thumbnail((128,128),Image.Resampling.LANCZOS)
                im.save(path)
            elif from_png and path.exists():
                with Image.open(path) as saved:
                    im=saved.copy()
                if im.width*h!=im.height*w or im.mode!=('RGBA' if alpha else 'RGB'):
                    raise ValueError(f'Incompatible source PNG: {key}')
            else:
                im=make(key,family,w,h)
                im.save(path)
            source_name='source/'+key+'.png'
            source_bytes=path.read_bytes()
            cached=previous is not None and source_name in previous.NameToInfo and previous.read(source_name)==source_bytes
            z.writestr(source_name,source_bytes)
            if family!='lod' and len([s for s in swatches if s[0]==family])<3:swatches.append((family,key,im.resize((168,144))))
            mobile_name='Android/SAMP/bastion/tex/'+key+'.btx'
            if key in opacity:
                spec = opacity[key]
                if set(spec['ranges']) != {slot[1] for slot in slots}:
                    raise ValueError(f'Missing opacity range for {key}')
                mobile = mobile_opacity(im, spec['default'])
                overrides = {}
                for dictionary, limits in spec['ranges'].items():
                    token = spec['overrides'].get(dictionary)
                    if limits == spec['default'] and token is None:
                        continue
                    if not token or not re.fullmatch(r'bv_[a-f0-9]{16}', token):
                        raise ValueError((key, dictionary, token))
                    if overrides.setdefault(token, limits) != limits:
                        raise ValueError(f'Conflicting opacity for {token}')
                for token, limits in overrides.items():
                    z.writestr('Android/SAMP/bastion/tex/' + token + '.btx', mobile_opacity(im, limits))
            elif cached:
                mobile=previous.read(mobile_name)
                reused+=1
            else:
                mob=im.convert('RGBA');mob.thumbnail((256,256),Image.Resampling.LANCZOS);raw=mob.tobytes();body=zlib.compress(raw,9)
                mobile=b'BTX1'+struct.pack('<III',*mob.size,len(body))+body
            z.writestr(mobile_name,mobile)
            for n in set(t[0] for t in slots):
                paths=[f'PC/pack/models/gta3.img/{d}.txd/{n}.tex' for name,d,*_ in slots if name==n]
                old_path=next((p for p in paths if cached and key not in opacity and key not in source_aspects and p in previous.NameToInfo
                               and not (key=='rooftiles1' and '/lodcunty.txd/' in p)),None)
                if key in world_assets['masks']:
                    payload=native_rgba(n,'',im,0x1106,encoder.RW_VERSION)
                elif old_path:
                    payload=previous.read(old_path)
                else:
                    native_source=src/(n+'.png')
                    if n!=key and (not native_source.exists() or not native_source.samefile(path)):
                        native_source.write_bytes(source_bytes)
                    payload=encoder.street_native(n)
                    if key in native_masks:
                        payload=refine_cutout_alpha(payload,im,optimize_mesh=key in mesh_masks)
                assert payload[32:64].partition(b'\0')[0].decode()==n
                variants = {im.size: payload}
                for _, d, sw, sh, _ in (t for t in slots if t[0] == n):
                    native = payload
                    if key in source_aspects:
                        size = (256 * sw // max(sw, sh), 256 * sh // max(sw, sh))
                        if size not in variants:
                            resized = im.resize(size, Image.Resampling.LANCZOS)
                            variants[size] = encoder.encode_street_image(n, resized)
                        native = variants[size]
                    if key == 'rooftiles1' and d == 'lodcunty':
                        distant = im.resize((128,128),Image.Resampling.LANCZOS)
                        native = encoder.encode_street_image(n,distant)
                    if key in native_masks:
                        mask = native_masks[key][d].encode('ascii')
                        native = native[:64] + mask.ljust(32,b'\0') + native[96:]
                        # RenderWare dictionaries can use the same silhouette at different opacity.
                        if key in world_assets.get('alpha_maxima', {}):
                            limit = world_assets['alpha_maxima'][key][d]
                            channel = im.getchannel('A')
                            peak = channel.getextrema()[1]
                            if not 0 < limit <= peak:
                                raise ValueError(f'Invalid opacity for {key} in {d}')
                            if peak != limit:
                                variant = im.copy()
                                variant.putalpha(channel.point([min(255,round(value*limit/peak)) for value in range(256)]))
                                native = native_rgba(n,mask.decode('ascii'),variant,0x1106,encoder.RW_VERSION)
                    if key in opacity:
                        adjusted = adjust_opacity(im, opacity[key]['ranges'][d])
                        if adjusted is not im:
                            if native[100:104] == b'DXT5':
                                native = refine_cutout_alpha(native, adjusted, optimize_mesh=key in mesh_masks)
                            else:
                                mask_name = native[64:96].rstrip(bytes(1)).decode('ascii')
                                native = native_rgba(n, mask_name, adjusted, 0x1106, encoder.RW_VERSION)
                    z.writestr('PC/pack/models/gta3.img/'+d+'.txd/'+n+'.tex',native);entries.append([key,d])
    z.write(root/'opacity-ranges.json', 'source/opacity-ranges.json')
    import variant_materials
    variant_materials.package(root,inventory,z,encoder,native_rgba,entries)
    count=len(set(d for k,d in entries))
    z.write(repo.parent/'streets/Install-PC.ps1','PC/Install-PC.ps1')
    z.writestr('PC/Install.cmd',('@echo off\r\npowershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File "%~dp0Install-PC.ps1" -ModName Bastion-Original -DictionaryCount '+str(count)+' %*\r\npause\r\n').encode())
    z.write(__file__,'source/materials.py')
    for manifest in batch_manifests:
        z.write(manifest, 'source/batches/' + manifest.name)
    z.writestr('source/encoder.sha256',signature)
    for dependency in ('lowrise-distance.json','theater-blocks.json','retail-courts.json','lombard-facades.json','vegas-arcades.json','hotel-distant-panels.json','airfield-distance.json','uptown-windows.json','shared-surfaces.json','ferry-hall.json','print-props.json','florist-fronts.json','record-shops.json','pavement-edges.json','wharf-fittings.json','tideglass-wharf.json','campus-cafes.json','dining-frontages.json','resort-details.json','hotel-architecture.json','motel-frontages.json','civic-exteriors.json','city-landmarks.json','road-structures.json','city-concrete.json','parking-areas.json','pedestrian-streets.json','bastion-world-assets.json','roof-landmarks.json','city-ground.json','industrial-blocks.json','suburban-housing.json','outdoor-posters.json','rail-network.json','city-junctions.json','terminal-structures.json','airport-finishes.json','airport-wayfinding.json','airport-art.json','hotel-facade-art.json','city-sign-art.json','display-window-prompts.json','distant_housing.py','housing-distance.json','distant_roads.py','distant-roads.json','palm-bark-prompts.json','civic_placards.py','service_surfaces.py','open-mesh-masks.json','depot_shops.py','depot-specs.json','boardwalk_fronts.py','boardwalk-specs.json','pier-art-prompts.json','east_blocks.py','east-block-specs.json','fremont_trim.py','fremont-specs.json','marine_fittings.py','marine-specs.json','victorian_houses.py','victorian-specs.json','roof_decks.py','deck-specs.json','city_venues.py','venue-specs.json','pool_materials.py','pool-specs.json','site_notices.py','notice-specs.json','city_kitchens.py','kitchen-specs.json','salvage_yard.py','yard-specs.json','rubble-tile.png','litter-tile.png','waste-prompts.json','traffic_fixtures.py','traffic-specs.json','street_kiosks.py','kiosk-specs.json','city_equipment.py','equipment-specs.json','port_fittings.py','port-specs.json','bridge_works.py','bridge-specs.json','shared_surfaces.py','shared-specs.json','shop_shades.py','shade-specs.json','skull-rock-prompt.txt','warehouse_cases.py','case-specs.json','city_vents.py','vent-specs.json','matched-layouts.json','city_gardens.py','garden-specs.json','sports.py','sport-specs.json','city_tanks.py','tank-specs.json','metalwork.py','metalwork-specs.json','quarries.py','quarry-specs.json','city_fabrics.py','fabric-specs.json','city_lighting.py','lighting-specs.json','poster-prompts.json','city_piers.py','pier-specs.json','tideline-prompt.txt','city_transit.py','transit-specs.json','city_floors.py','city-floors.json','city_doors.py','door-specs.json','urban_roofs.py','urban-roofs.json','city_fronts.py','city-facades.json','cutout_alpha.py','cutout-masks.json','cutout-prompts.json','freight.py','freight-specs.json','street-expansion.json','utility_surfaces.py','utility-specs.json','fence_mesh.py','wire-master.png','elevations.py','elevation-specs.json','workshop.py','workshop-specs.json','interior_finishes.py','interior-specs.json','glazing.py','window-specs.json','plant_surfaces.py','plant-specs.json','bark-master.png','hedge-master.png','terrain.py','terrain-specs.json','garage_finishes.py','garage-specs.json','roller-steel.png','industrial.py','surface-specs.json','roofing.py','roof-specs.json','material-aliases.json','streetscape.py','street-specs.json','facades.py','facade-specs.json','flooring.py','floor-specs.json','prop_finish.py','prop-slots.json'):
        z.write(root/dependency,'source/'+dependency)
with zipfile.ZipFile(pending) as z:
    assert len(z.namelist())==len(set(z.namelist())) and z.testzip() is None
    if from_png:
        for path in src.glob('*.png'):
            key=path.stem.lower()
            if key not in inventory:
                continue
            required=[f'Android/SAMP/bastion/tex/{key}.btx']
            required.extend(f'PC/pack/models/gta3.img/{d}.txd/{name}.tex'
                            for name,d,*_ in inventory[key])
            missing=[entry for entry in required if entry not in z.NameToInfo]
            if missing:
                raise ValueError(f'Missing packaged texture for {path.name}: {missing[0]}')
pending.replace(archive)
sheet=Image.new('RGB',(3*180,((len(swatches)+2)//3)*177),'#202421');draw=ImageDraw.Draw(sheet)
for i,(_,n,im) in enumerate(swatches):
    x=(i%3)*180+6;y=(i//3)*177+5;sheet.paste(im,(x,y));draw.text((x,y+146),n,fill='white')
sheet.save(root/'preview.jpg',quality=92)
print(len(set(k for k,d in entries)),len(entries),count)
print('Reused encodings:',reused)

