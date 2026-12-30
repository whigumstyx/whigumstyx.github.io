package grove.blocks;

final class Station {
    final String kind;
    Stack[] slots;
    int input, inputN, fuel, fuelN, output, outputN;
    int burn, burnMax, cook;

    private Station(String kind) {
        this.kind = kind;
    }

    static Station chest() {
        Station st = new Station("chest");
        st.slots = Inventory.blank(27);
        return st;
    }

    static Station furnace() {
        return new Station("furnace");
    }

    boolean worth() {
        if ("chest".equals(kind)) {
            for (Stack slot : slots) {
                if (slot.id != 0 && slot.n > 0) return true;
            }
            return false;
        }
        return inputN > 0 || fuelN > 0 || outputN > 0 || burn > 0;
    }
}
