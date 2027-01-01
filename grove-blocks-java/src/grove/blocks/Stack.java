package grove.blocks;

class Stack {
    int id;
    int n;

    Stack() {}

    Stack(int id, int n) {
        this.id = id;
        this.n = n;
    }

    void clear() {
        id = 0;
        n = 0;
    }

    Stack copy() {
        return new Stack(id, n);
    }
}
