#!/usr/bin/env python3
"""Generates data/sample/demo_family.ged - an entirely FICTIONAL demonstration family
(the 'Hartwell' family) covering 7 generations, half-siblings, an adoption, cousins,
an unverified branch, a royal-claim branch and a fictional mythology branch."""
import random
random.seed(7)
people, fams = [], []
def P(given, sur, sex, birth, place, death=None, occu=None, title=None, note=None, branch=None, conf=None, src=True, root=False):
    i = len(people) + 1
    people.append(dict(x=f"@I{i}@", given=given, sur=sur, sex=sex, birth=birth, place=place, death=death,
                       occu=occu, title=title, note=note, branch=branch, conf=conf, src=src, root=root, famc=[], fams=[]))
    return people[-1]
def F(h, w, kids, adopted=()):
    f = dict(x=f"@F{len(fams)+1}@", h=h, w=w, kids=kids, adopted=set(k['x'] for k in adopted))
    fams.append(f)
    for p in (h, w):
        if p: p['fams'].append(f['x'])
    for k in kids: k['famc'].append((f['x'], 'adopted' if k['x'] in f['adopted'] else None))
    return f
# Generation 6 (oldest)
g6a = P("Edmund","Hartwell","M","1792","Yorkshire, England","1861","wool merchant")
g6b = P("Margaret","Ashcombe","F","1796","Yorkshire, England","1870")
g6c = P("Frederick","Lindqvist","M","1801","Uppsala, Sweden","1874","sea captain")
g6d = P("Ingrid","Holm","F","1805","Uppsala, Sweden","1880")
# Generation 5
g5a = P("Thomas","Hartwell","M","1824","Leeds, England","1889","soldier")
g5b = P("Elsa","Lindqvist","F","1830","Stockholm, Sweden","1902","teacher")
g5c = P("Mary","Hartwell","F","1827","Leeds, England","1899")
F(g6a,g6b,[g5a,g5c]); F(g6c,g6d,[g5b])
# Generation 4
g4a = P("William","Hartwell","M","1856","Boston, Massachusetts","1921","banker")
g4b = P("Clara","Fontaine","F","1860","Savannah, Georgia","1938")
g4c = P("Anders","Hartwell","M","1859","Boston, Massachusetts","1930","farmer")
F(g5a,g5b,[g4a,g4c])
# Generation 3
g3a = P("Henry","Hartwell","M","1888","Savannah, Georgia","1960","lawyer")
g3b = P("Rose","Delgado","F","1892","San Antonio, Texas","1971","nurse")
g3c = P("Louisa","Hartwell","F","1890","Savannah, Georgia","1975","minister")
g3d = P("Walter","Hartwell","M","1885","Boston, Massachusetts","1950","athlete")
F(g4a,g4b,[g3a,g3c]); F(g4c,None,[g3d])
# Generation 2
g2a = P("George","Hartwell","M","1921","Austin, Texas","1994","firefighter")
g2b = P("June","Okafor","F","1925","Chicago, Illinois","2008","history teacher")
g2c = P("Ruth","Hartwell","F","1923","Austin, Texas","2015","pilot")
g2d = P("Frank","Hartwell","M","1918","Denver, Colorado","1990","mayor")
F(g3a,g3b,[g2a,g2c]); F(g3d,None,[g2d])
# Generation 1 (parents) - includes half-siblings via second marriage
g1a = P("Daniel","Hartwell","M","1958","Austin, Texas",occu="engineer")
g1b = P("Lisa","Nakamura","F","1961","Sacramento, California",occu="pastry chef")
g1c = P("Karen","Brennan","F","1966","Dublin, Ireland",occu="veterinarian")
g1d = P("Paul","Hartwell","M","1955","Austin, Texas","2020","coach")
F(g2a,g2b,[g1a,g1d])
# Generation 0
root = P("Avery","Hartwell","U","1990","Austin, Texas",occu="network founder (placeholder home person)",root=True,note="Demo home person. Replace with your own GEDCOM.")
sib = P("Morgan","Hartwell","F","1993","Austin, Texas",occu="graphic designer")
half = P("Reese","Hartwell","M","1999","Portland, Oregon",occu="lifeguard")
adopted = P("Jordan","Hartwell","M","1995","Seoul, South Korea",occu="sales manager")
cousin1 = P("Sam","Hartwell","F","1988","Denver, Colorado",occu="personal trainer")
F(g1a,g1b,[root,sib,adopted],adopted=[adopted]); F(g1a,g1c,[half]); F(g1d,None,[cousin1])
# Unverified branch with a royal claim (no sources)
u1 = P("Lady Beatrix","Ashcombe","F","1760","Kent, England","1820",title="Countess (family legend)",note="Claimed royal connection; unverified family legend",branch="unverified",conf="unverified",src=False)
u2 = P("Reginald","Ashcombe","M","1758","Kent, England","1815",branch="unverified",conf="possible",src=False)
F(u2,u1,[g6b])
# Fictional mythology branch kept separate
m1 = P("Aldric","the Stormborn","M","",  "Mythic North", note="FICTIONAL mythology branch for fantasy seasons", branch="fictional", conf="unverified", src=False)
m2 = P("Seraphine","of the Vale","F","", "Mythic North", note="FICTIONAL mythology branch for fantasy seasons", branch="fictional", conf="unverified", src=False)
m3 = P("Corwin","Stormborn","M","", "Mythic North", branch="fictional", conf="unverified", src=False, death="Y")
F(m1,m2,[m3])
out = ["0 HEAD","1 SOUR ZMF_DEMO","1 GEDC","2 VERS 5.5.1","2 FORM LINEAGE-LINKED","1 CHAR UTF-8","1 NOTE Entirely fictional demonstration family for WorldFamilyTree RTV.",
       "0 @S1@ SOUR","1 TITL Demo Parish Register (fictional)"]
for p in people:
    out += [f"0 {p['x']} INDI", f"1 NAME {p['given']} /{p['sur']}/", f"1 SEX {p['sex']}"]
    if p['birth'] or p['place']:
        out.append("1 BIRT")
        if p['birth']: out.append(f"2 DATE {p['birth']}")
        if p['place']: out.append(f"2 PLAC {p['place']}")
    if p['death']:
        out.append("1 DEAT" + (" Y" if p['death']=="Y" else ""))
        if p['death'] != "Y": out.append(f"2 DATE {p['death']}")
    if p['occu']: out.append(f"1 OCCU {p['occu']}")
    if p['title']: out.append(f"1 TITL {p['title']}")
    if p['note']: out.append(f"1 NOTE {p['note']}")
    if p['src']: out += ["1 SOUR @S1@", "2 PAGE entry %d" % random.randint(1,400), "2 QUAY 3"]
    if p['branch']: out.append(f"1 _ZMF_BRANCH {p['branch']}")
    if p['conf']: out.append(f"1 _ZMF_CONF {p['conf']}")
    if p['root']: out.append("1 _ZMF_ROOT Y")
    for fx, ped in p['famc']:
        out.append(f"1 FAMC {fx}")
        if ped: out.append(f"2 PEDI {ped}")
    for fx in p['fams']: out.append(f"1 FAMS {fx}")
for f in fams:
    out.append(f"0 {f['x']} FAM")
    if f['h']: out.append(f"1 HUSB {f['h']['x']}")
    if f['w']: out.append(f"1 WIFE {f['w']['x']}")
    for k in f['kids']: out.append(f"1 CHIL {k['x']}")
out.append("0 TRLR")
open("data/sample/demo_family.ged","w").write("\n".join(out)+"\n")
print(len(people),"people",len(fams),"families")
