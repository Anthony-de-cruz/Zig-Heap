const std = @import("std");

pub const AllocationStrategy = enum { Remap, NewMap };

const AllocationError = error{ FailedToGetPageSize, FailedToMapMemory };

/// A general purpose memory allocator.
pub const Allocator = struct {
    strategy: AllocationStrategy,
    head: ?*Map,

    pub fn init(strategy: AllocationStrategy) Allocator {
        return Allocator{ .strategy = strategy, .head = null };
    }

    pub fn alloc(self: *Allocator, size: usize) AllocationError![]u8 {
        if (self.head == null) {
            self.head = try Map.init(size, null, null);
        }
        //self.head = null;

        const chunk: *Chunk = try (self.head orelse unreachable).alloc(size, self.strategy);
        return chunk.get_user_slice();
        //return self.head.?.alloc(size, self.strategy);
    }

    ///
    pub fn free(self: *Allocator, ptr: []u8) void {
        const chunk: *Chunk = Chunk.dereference_user_slice(ptr);

        // Log
        var buffer: [256]u8 = undefined;
        const res = chunk.to_string(&buffer);
        if (res) |msg| {
            std.debug.print("Freeing {s}\n", .{msg});
        } else |err| {
            std.debug.print("Failed to log chunk: {}\n", .{err});
        }

        chunk.free();

        var map = chunk.parent;
        if (map.head.next != map.head)
            return;

        if (map == self.head)
            self.head = if (map.next == map) null else map.next;

        map.deinit();
    }
};

/// Represents a single memory mapping.
/// This can form a doubly linked list to other memory maps.
const Map = struct {
    /// The size of the memory map.
    size: usize,
    /// The head chunk.
    head: *Chunk,
    /// The next memory map.
    next: *Map,
    /// The previous memory map.
    prev: *Map,

    /// Map the required memory.
    pub fn init(requested_size: usize, next: ?*Map, prev: ?*Map) AllocationError!*Map {
        // Calculate the number of pages required.
        const required_size = requested_size + @sizeOf(Map) + @sizeOf(Chunk);
        var pages: usize = required_size / std.heap.page_size_max;
        if (pages == 0) {
            pages = 1;
        } else if (required_size % std.heap.page_size_max > 0) {
            pages += 1;
        }
        const new_size: usize = pages * std.heap.page_size_max;

        const result: usize = std.os.linux.mmap(
            null,
            new_size,
            std.os.linux.PROT.READ | std.os.linux.PROT.WRITE,
            .{ .TYPE = std.os.linux.MAP_TYPE.PRIVATE, .ANONYMOUS = true },
            -1,
            0,
        );
        if (result == std.math.maxInt(usize)) {
            // Todo: Handle errno.
            // const errno = std.posix.errno(result);
            return AllocationError.FailedToMapMemory;
        }

        // Create a new head chunk.
        const new_chunk: *Chunk = @ptrFromInt(result + @sizeOf(Map));
        new_chunk.size = new_size - @sizeOf(Map) - @sizeOf(Chunk);
        new_chunk.isFree = false;
        new_chunk.next = new_chunk;
        new_chunk.prev = new_chunk;

        var buffer: [256]u8 = undefined;
        const res = new_chunk.to_string(&buffer);
        if (res) |msg| {
            std.log.info("{s}\n", .{msg});
        } else |err| {
            std.log.err("Failed to log chunk: {}\n", .{err});
        }

        // Create new map metadata.
        const new_map: *Map = @ptrFromInt(result);
        new_map.size = new_size;
        new_map.head = new_chunk;
        new_map.next = next orelse new_map;
        new_map.prev = prev orelse new_map;
        new_chunk.parent = new_map;

        return new_map;
    }

    /// Unmap the memory.
    pub fn deinit(self: *Map) void {
        // Remove from the doubly linked list.
        if (self.next != self) {
            self.next.prev = self.prev;
        }
        if (self.prev != self) {
            self.prev.next = self.next;
        }

        std.log.debug("Unmapping {*}\n", .{self});
        const result: usize = std.os.linux.munmap(@as([*]u8, @ptrCast(self)), self.size);

        // We can assume that this will never actually fail.
        if (result == std.math.maxInt(usize)) {
            var buf: [32]u8 = undefined;
            const msg: []u8 = std.fmt.bufPrint(
                buf[0..],
                "munmap failed: (errno {})\n",
                .{std.posix.errno(result)},
            ) catch @panic("munmap failed. (errno ??)\n");
            @panic(msg);
        }
    }

    ///
    pub fn alloc(self: *Map, size: usize, strategy: AllocationStrategy) AllocationError!*Chunk {
        var free_chunk: *Chunk = self.head;
        std.log.debug("WHAT THE FUCK\n", .{});
        while (!free_chunk.isFree or free_chunk.size <= size) {
            if (free_chunk.next != self.head) {
                // Keep iterating until we either find an appropriate chunk.
                free_chunk = free_chunk.next;
                continue;
            }
            // If we don't have enough space, attempt to allocate more memory.
            switch (strategy) {
                AllocationStrategy.Remap => {
                    self.grow(1234) catch {
                        // Fallback to creating a new map on failure to grow.
                        const new_map: *Map = try Map.init(size, self.next, self);
                        free_chunk = try new_map.alloc(size, strategy);
                    };
                },
                AllocationStrategy.NewMap => {
                    const new_map: *Map = try Map.init(size, self.next, self);
                    free_chunk = try new_map.alloc(size, strategy);
                },
            }
            break;
        }

        free_chunk.isFree = false;
        return free_chunk;
    }

    /// Populate the given buffer with map metadata.
    pub fn to_string(self: *const Map, buf: []u8) ![]u8 {
        return std.fmt.bufPrint(
            buf,
            "{*}, size = {}, head = {*}, next = {*}, prev = {*}",
            .{ self, self.size, self.head, self.next, self.prev },
        );
    }

    /// Grow the given map so that the last chunk can accommodate the required space.
    fn grow(self: *Map, required_space: usize) AllocationError!void {
        _ = self;
        _ = required_space;
        @panic("Remap alloc strategy not implemented.");
        // Calculate the new size.
        //required_space = 12;
        //std.heap.page_size_max;
        //const result: usize = std.os.linux.mremap(@as([*]u8, @ptrCast(self)), self.size, 1234, 0);
        //if (result == std.math.maxInt(usize)) {}
    }
};

/// Represents a single chunked memory allocation.
/// This can form a doubly linked list to other chunks.
const Chunk = struct {
    /// The space available to the user. This does not include the struct itself.
    size: usize,
    /// Whether the chunk is free for allocation.
    isFree: bool,
    /// The parent map. Required in order to free the map.
    parent: *Map,
    /// The next chunk.
    next: *Chunk,
    /// The previous chunk.
    prev: *Chunk,

    pub fn alloc(self: *Chunk) void {
        self.isFree = false;

        // Truncate this chunk to
    }

    /// Free up this chunk, coalescing with any adjecent chunks.
    pub fn free(self: *Chunk) void {
        self.isFree = true;

        // Coalesce with any non head free neighbouring chunks.
        var current = self;

        // Coalesce previous chunk.
        if (current.parent.head != current and current.prev.isFree) {
            current.prev.next = current.next;
            current.next.prev = current.prev;
            current.prev.size += current.size + @sizeOf(Chunk);
            current = current.prev;
        }
        // Coalesce next chunk.
        if (current.parent.head != current.next and current.next.isFree) {
            current.next = current.next.next;
            current.size += current.next.size + @sizeOf(Chunk);
        }
    }

    /// Get a pointer to the user space associated with this chunk.
    pub fn get_user_slice(self: *const Chunk) []u8 {
        return (@as([*]u8, @ptrCast(@constCast(self))) + @sizeOf(Chunk))[0..self.size];
    }

    /// Get a pointer to chunk metadata from a user space pointer.
    pub fn dereference_user_slice(ptr: []u8) *Chunk {
        return @ptrCast(@alignCast(@as([*]u8, @ptrCast(@constCast(ptr))) - @sizeOf(Chunk)));
    }

    /// Populate the given buffer with chunk metadata.
    pub fn to_string(self: *const Chunk, buf: []u8) std.fmt.BufPrintError![]u8 {
        return std.fmt.bufPrint(
            buf,
            "{*}, size = {}, isFree = {}, next = {*}, prev = {*}",
            .{ self, self.size, self.isFree, self.next, self.prev },
        );
    }

    fn truncate(self: *Chunk) void {
        if (!self.isFree)
            @panic("Attempted to truncate user memory.");
    }
};
