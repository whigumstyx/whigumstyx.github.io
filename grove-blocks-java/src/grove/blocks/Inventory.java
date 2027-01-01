package grove.blocks;

final class Inventory {
    static final int HOTBAR = 9;

    final Stack[] hot = blank(HOTBAR);
    final Stack[] main = blank(27);
    final Stack[] craft = blank(4);
    final Stack[] bench = blank(9);
    final Stack cursor = new Stack();
    int selected;

    static Stack[] blank(int n) {
        Stack[] slots = new Stack[n];
        for (int i = 0; i < n; i++) slots[i] = new Stack();
        return slots;
    }

    static void clear(Stack[] list) {
        for (Stack slot : list) slot.clear();
    }

    void stockStarter() {
        clear(hot);
        clear(main);
        clear(craft);
        clear(bench);
        cursor.clear();
        hot[0].id = Catalog.AXE;
        hot[0].n = 1;
        hot[1].id = Catalog.PICK;
        hot[1].n = 1;
        hot[2].id = Catalog.SHOVEL;
        hot[2].n = 1;
        hot[3].id = Catalog.HOE;
        hot[3].n = 1;
        hot[4].id = Catalog.TORCH;
        hot[4].n = 16;
        main[0].id = Catalog.STICK;
        main[0].n = 8;
        main[1].id = Catalog.COAL;
        main[1].n = 8;
        selected = 0;
    }

    int heldId() {
        Stack slot = hot[selected];
        return slot.n > 0 ? slot.id : 0;
    }

    int countIn(Stack[] list, int id) {
        int n = 0;
        for (Stack slot : list) if (slot.id == id) n += slot.n;
        return n;
    }

    int countOf(int id) {
        if (id == 0) return 0;
        int n = countIn(hot, id) + countIn(main, id) + countIn(craft, id) + countIn(bench, id);
        if (cursor.id == id) n += cursor.n;
        return n;
    }

    int roomIn(Stack[] list, int id) {
        int max = Catalog.stackLimit(id);
        int room = 0;
        for (Stack slot : list) {
            if (slot.n == 0) room += max;
            else if (slot.id == id) room += max - slot.n;
        }
        return room;
    }

    boolean canFit(int id, int n) {
        return roomIn(hot, id) + roomIn(main, id) >= n;
    }

    int pourInto(Stack[] list, int id, int n) {
        int max = Catalog.stackLimit(id);
        for (Stack slot : list) {
            if (n == 0) break;
            if (slot.id == id && slot.n < max) {
                int add = Math.min(max - slot.n, n);
                slot.n += add;
                n -= add;
            }
        }
        for (Stack slot : list) {
            if (n == 0) break;
            if (slot.n == 0) {
                int add = Math.min(max, n);
                slot.id = id;
                slot.n = add;
                n -= add;
            }
        }
        return n;
    }

    int give(int id, int n) {
        if (id == 0 || n <= 0) return 0;
        int left = pourInto(hot, id, n);
        left = pourInto(main, id, left);
        return n - left;
    }

    int takeFrom(Stack[] list, int id, int n) {
        for (int i = list.length - 1; i >= 0 && n > 0; i--) {
            Stack slot = list[i];
            if (slot.id != id || slot.n < 1) continue;
            int sub = Math.min(slot.n, n);
            slot.n -= sub;
            n -= sub;
            if (slot.n <= 0) slot.clear();
        }
        return n;
    }

    boolean take(int id, int n) {
        if (countOf(id) < n) return false;
        int left = takeFrom(hot, id, n);
        left = takeFrom(main, id, left);
        left = takeFrom(craft, id, left);
        left = takeFrom(bench, id, left);
        if (left > 0 && cursor.id == id) {
            int sub = Math.min(cursor.n, left);
            cursor.n -= sub;
            left -= sub;
            if (cursor.n <= 0) cursor.clear();
        }
        return left == 0;
    }

    static void write(Stack stack, int id, int n) {
        if (id == 0 || n <= 0) {
            stack.clear();
            return;
        }
        stack.id = id;
        stack.n = n;
    }

    static void moveInto(Stack from, Stack[] targets) {
        if (from.n == 0) return;
        int id = from.id;
        int max = Catalog.stackLimit(id);
        for (Stack target : targets) {
            if (from.n == 0) break;
            if (target.id == id && target.n < max) {
                int add = Math.min(max - target.n, from.n);
                target.n += add;
                from.n -= add;
            }
        }
        for (Stack target : targets) {
            if (from.n == 0) break;
            if (target.n == 0) {
                int add = Math.min(max, from.n);
                target.id = id;
                target.n = add;
                from.n -= add;
            }
        }
        if (from.n == 0) from.id = 0;
    }

    void leftClick(Stack stack) {
        if (cursor.n == 0) {
            if (stack.n == 0) return;
            cursor.id = stack.id;
            cursor.n = stack.n;
            write(stack, 0, 0);
            return;
        }
        int max = Catalog.stackLimit(cursor.id);
        if (stack.n == 0 || stack.id == cursor.id) {
            int room = max - stack.n;
            int add = Math.min(room, cursor.n);
            if (add > 0) {
                if (stack.n == 0) stack.id = cursor.id;
                stack.n += add;
                cursor.n -= add;
                if (cursor.n <= 0) cursor.clear();
            }
            return;
        }
        Stack tmp = stack.copy();
        write(stack, cursor.id, cursor.n);
        cursor.id = tmp.id;
        cursor.n = tmp.n;
    }

    void rightClick(Stack stack) {
        if (cursor.n == 0) {
            if (stack.n == 0) return;
            int takeN = (stack.n + 1) / 2;
            cursor.id = stack.id;
            cursor.n = takeN;
            stack.n -= takeN;
            if (stack.n <= 0) write(stack, 0, 0);
            return;
        }
        int max = Catalog.stackLimit(cursor.id);
        if (stack.n == 0) {
            write(stack, cursor.id, 1);
            cursor.n -= 1;
            if (cursor.n <= 0) cursor.clear();
            return;
        }
        if (stack.id == cursor.id && stack.n < max) {
            stack.n += 1;
            cursor.n -= 1;
            if (cursor.n <= 0) cursor.clear();
            return;
        }
        if (stack.id != cursor.id) {
            Stack tmp = stack.copy();
            write(stack, cursor.id, cursor.n);
            cursor.id = tmp.id;
            cursor.n = tmp.n;
        }
    }

    void takeOutput(Stack stack, int button) {
        if (stack.n == 0) return;
        if (cursor.n == 0) {
            int n = button == 2 ? (stack.n + 1) / 2 : stack.n;
            cursor.id = stack.id;
            cursor.n = n;
            stack.n -= n;
            return;
        }
        if (cursor.id != stack.id || cursor.n >= Catalog.stackLimit(stack.id)) return;
        int room = Catalog.stackLimit(stack.id) - cursor.n;
        int n = button == 2 ? 1 : Math.min(room, stack.n);
        cursor.n += n;
        stack.n -= n;
    }

    Catalog.CraftHit gridResult(Stack[] slots, int width) {
        int[] ids = new int[slots.length];
        for (int i = 0; i < slots.length; i++) ids[i] = slots[i].n > 0 ? slots[i].id : 0;
        return Catalog.matchCraft(ids, width, slots.length / width);
    }

    boolean craftOnce(Stack[] slots, int width) {
        Catalog.CraftHit hit = gridResult(slots, width);
        if (hit == null) return false;
        int out = hit.recipe.out;
        int n = hit.recipe.n;
        int max = Catalog.stackLimit(out);
        if (cursor.n > 0 && (cursor.id != out || cursor.n + n > max)) return false;
        for (int i : hit.cells) {
            slots[i].n -= 1;
            if (slots[i].n <= 0) slots[i].clear();
        }
        if (cursor.n == 0) {
            cursor.id = out;
            cursor.n = n;
        } else cursor.n += n;
        return true;
    }

    void craftAll(Stack[] slots, int width) {
        int guard = 0;
        while (guard++ < 64) {
            Catalog.CraftHit hit = gridResult(slots, width);
            if (hit == null || !canFit(hit.recipe.out, hit.recipe.n)) break;
            for (int i : hit.cells) {
                slots[i].n -= 1;
                if (slots[i].n <= 0) slots[i].clear();
            }
            give(hit.recipe.out, hit.recipe.n);
        }
    }

    void craftIntoHot(Stack[] slots, int width, int index) {
        Catalog.CraftHit hit = gridResult(slots, width);
        if (hit == null) return;
        Stack hotSlot = hot[index];
        int max = Catalog.stackLimit(hit.recipe.out);
        if (hotSlot.n > 0 && (hotSlot.id != hit.recipe.out || hotSlot.n + hit.recipe.n > max)) return;
        for (int i : hit.cells) {
            slots[i].n -= 1;
            if (slots[i].n <= 0) slots[i].clear();
        }
        if (hotSlot.n == 0) hotSlot.id = hit.recipe.out;
        hotSlot.n += hit.recipe.n;
    }

    void tickFurnaces(World world, double dt) {
        double leftBudget = Math.max(0, dt * 1000);
        java.util.Iterator<java.util.Map.Entry<String, Station>> it = world.stations.entrySet().iterator();
        while (it.hasNext()) {
            java.util.Map.Entry<String, Station> entry = it.next();
            Station st = entry.getValue();
            if (!"furnace".equals(st.kind)) continue;
            String[] parts = entry.getKey().split(",");
            int x = Integer.parseInt(parts[0]);
            int y = Integer.parseInt(parts[1]);
            int z = Integer.parseInt(parts[2]);
            if (world.get(x, y, z) != Catalog.FURNACE) {
                it.remove();
                continue;
            }
            double left = leftBudget;
            int guard = 0;
            while (left > 0 && guard++ < 96) {
                int product = st.input != 0 ? Catalog.smeltOf(st.input) : 0;
                boolean room = st.output == 0 || (st.output == product && st.outputN < Catalog.STACK_MAX);
                boolean canCook = product != 0 && st.inputN > 0 && room;
                if (st.burn <= 0) {
                    if (!(canCook && st.fuelN > 0 && Catalog.fuelOf(st.fuel) > 0)) {
                        if (st.cook != 0) st.cook = 0;
                        break;
                    }
                    int burns = Catalog.fuelOf(st.fuel);
                    st.fuelN -= 1;
                    if (st.fuelN <= 0) {
                        st.fuel = 0;
                        st.fuelN = 0;
                    }
                    st.burn = burns * Catalog.SMELT_MS;
                    st.burnMax = st.burn;
                }
                double untilDone = canCook ? Catalog.SMELT_MS - st.cook : left;
                double step = Math.min(left, Math.min(st.burn, Math.max(0, untilDone)));
                if (step <= 0) break;
                st.burn -= (int) step;
                left -= step;
                if (!canCook) {
                    st.cook = 0;
                    continue;
                }
                st.cook += (int) step;
                if (st.cook < Catalog.SMELT_MS) continue;
                st.cook -= Catalog.SMELT_MS;
                st.inputN -= 1;
                if (st.inputN <= 0) {
                    st.input = 0;
                    st.inputN = 0;
                    st.cook = 0;
                }
                st.output = product;
                st.outputN += 1;
            }
        }
    }
}
