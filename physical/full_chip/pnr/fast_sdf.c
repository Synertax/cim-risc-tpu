// Makes $sdf_annotate of Icarus Verilog fast enough for a flat netlist of 112,000 cells.
//
// For each cell of the SDF file, and for both ends of each wire, Icarus lists everything in the scope and compares name
// by name. On this chip that takes more than an hour. This library keeps the list of a large scope, which never changes
// during a simulation, and a table of its names. When Icarus compares the first name of the list with the one it wants,
// the list jumps to the wanted name, or ends if the scope has no such name. So it changes how fast a cell is found and
// not which one: still the first in the list with this name.
//
// Build: gcc -O2 -fno-builtin -shared -fPIC -I<icarus>/include/iverilog -o fast_sdf.so fast_sdf.c
// Use:   LD_PRELOAD=./fast_sdf.so vvp ...
#define _GNU_SOURCE
#include <dlfcn.h>
#include <stdlib.h>
#include <string.h>
#include <vpi_user.h>

#ifndef vpiInternalScope
#define vpiInternalScope 92
#endif
#define LARGE 1000   // Smaller scopes are left to Icarus
#define LISTS 16

struct list {
    vpiHandle scope;
    PLI_INT32 type;
    int size;
    vpiHandle *item;
    char **name;
    int *table;      // Position in the list + 1, or 0 for an empty place
    unsigned mask;
};
static struct list lists[LISTS];
static int n_lists;

// The search that is going on. Its address serves as the handle of the iterator.
static struct { struct list *list; int at, next; } walk;
#define WALK ((vpiHandle)&walk)

#define REAL(name) \
    static __typeof__(&name) real; \
    if (!real) real = (__typeof__(&name))dlsym(RTLD_NEXT, #name)

static vpiHandle list_items(PLI_INT32 type, vpiHandle scope) { REAL(vpi_iterate); return real(type, scope); }
static vpiHandle next_item(vpiHandle iterator) { REAL(vpi_scan); return real(iterator); }
static int compare(const char *a, const char *b) { REAL(strcmp); return real(a, b); }

// The place of this name in the table, or the empty place where it belongs
static int *place(const struct list *l, const char *name)
{
    unsigned i = 2166136261u;
    for (const char *c = name; *c; c++) i = (i ^ (unsigned char)*c) * 16777619u;
    for (i &= l->mask; l->table[i] && compare(name, l->name[l->table[i] - 1]); i = (i + 1) & l->mask) ;
    return &l->table[i];
}

static struct list *find_list(PLI_INT32 type, vpiHandle scope)
{
    for (int i = 0; i < n_lists; i++)
        if (lists[i].scope == scope && lists[i].type == type) return &lists[i];
    if (n_lists == LISTS) return NULL;

    struct list l = {.scope = scope, .type = type, .mask = 1};
    int room = 0;
    vpiHandle iterator = list_items(type, scope), item;
    while (iterator && (item = next_item(iterator))) {
        if (l.size == room) {
            room = room ? 2 * room : LARGE;
            l.item = realloc(l.item, room * sizeof *l.item);
        }
        l.item[l.size++] = item;
    }
    if (l.size < LARGE) {
        free(l.item);
        return NULL;
    }
    while (l.mask < 2u * l.size) l.mask = 2 * l.mask + 1;
    l.name = malloc(l.size * sizeof *l.name);
    l.table = calloc(l.mask + 1u, sizeof *l.table);
    for (int i = 0; i < l.size; i++) {
        l.name[i] = strdup(vpi_get_str(vpiName, l.item[i]));
        int *p = place(&l, l.name[i]);
        if (!*p) *p = i + 1;
    }
    lists[n_lists] = l;
    return &lists[n_lists++];
}

vpiHandle vpi_iterate(PLI_INT32 type, vpiHandle scope)
{
    struct list *l = NULL;
    if (scope && !walk.list && (type == vpiModule || type == vpiInternalScope)) l = find_list(type, scope);
    if (!l) return list_items(type, scope);
    walk.list = l;
    walk.at = -1;
    walk.next = 0;
    return WALK;
}

vpiHandle vpi_scan(vpiHandle iterator)
{
    if (iterator != WALK) return next_item(iterator);
    if (walk.next == walk.list->size) {
        walk.list = NULL;
        return NULL;
    }
    walk.at = walk.next++;
    return walk.list->item[walk.at];
}

char *vpi_get_str(PLI_INT32 property, vpiHandle item)
{
    REAL(vpi_get_str);
    if (walk.list && walk.at >= 0 && property == vpiName && item == walk.list->item[walk.at])
        return walk.list->name[walk.at];
    return real(property, item);
}

int strcmp(const char *wanted, const char *name)
{
    if (walk.list && walk.at >= 0 && name == walk.list->name[walk.at]) {
        int i = *place(walk.list, wanted) - 1;
        if (i < 0) walk.next = walk.list->size;
        else if (i > walk.at) walk.next = i;
    }
    return compare(wanted, name);
}

PLI_INT32 vpi_free_object(vpiHandle object)
{
    REAL(vpi_free_object);
    if (object != WALK) return real(object);
    walk.list = NULL;
    return 1;
}
