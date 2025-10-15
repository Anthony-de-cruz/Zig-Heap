const std = @import("std");
const alloc = @import("heap.zig");

test "attempt to map" {
    var allocator = alloc.Allocator.init(alloc.AllocationStrategy.NewMap);
    const ptr: []u8 = try allocator.alloc(123);
    defer allocator.free(ptr);

    std.mem.copyForwards(u8, ptr, "HELLO WORLD\n");
    
    std.debug.print("0x{X}\n", .{ptr});
}
