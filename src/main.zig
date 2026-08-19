// Librairies
const std = @import("std");
const c = @cImport({
    @cInclude("SDL3/SDL.h");
});

// Global constants
const expectEqual = std.testing.expectEqual;
const Vec4 = @Vector(4, f32);
const Vec3 = @Vector(3, f32);
const infinity: f32 = std.math.inf(f32);
const pi: f32 = std.math.pi;
const image_width: i16 = 1080;
const image_height: i16 = 720;
var rand: std.Random = undefined;
const stack_size: usize = 8000000000;
var kill_switch: bool = false;

// Structs
const Ray = struct {
    //contains an origin in 3d space
    // Here described with a 3 vec
    origin: Vec3 = @splat(0),
    direction: Vec3 = @splat(0),

    pub fn at(r: *const Ray, t: f32) Vec3 {
        return r.origin + @as(Vec3, @splat(t)) * r.direction;
    }
};

const Camera = struct {
    aspect_ratio: f32 = 1.0,
    center: Vec3 = @Vector(3, f32){ 0, 0, 0 },
    pixel00_loc: Vec3 = @Vector(3, f32){ 0, 0, 0 },
    pixel_delta_u: Vec3,
    pixel_delta_v: Vec3,
    samples_per_pixel: usize = 10,
    pixel_samples_scale: f32,
    max_depth: u8 = 10,

    // ray color determines what color to assign to the pixel buffer, based on the ray that has been shot at that pixel's location
    // We call hit to determine whether or not an object has been hit
    pub fn rayColor(camera: *Camera, r: *Ray, depth: u8, world: std.ArrayList(Hittable)) Vec4 {

        // Exceeded maximum depth
        if (depth <= 0) return @as(Vec4, @splat(0));

        var rec: HitRecord = .{ .frontFace = false, .normal = @as(Vec3, @splat(0)), .p = @as(Vec3, @splat(0)), .t = 0.0, .material = undefined };

        var interval: Interval = .{ .min = 0.001, .max = infinity };

        //if we hit something, return a colour value equal to gray * normal (which is initialized at 0?) + white(no alpha)
        if (hit(r, &interval, &rec, world)) {
            var scattered: Ray = undefined;
            var attenuation: Vec4 = undefined;

            switch (rec.material) {
                .lambertian => |lambertian| {
                    if (lambertian.scatter(&rec, &attenuation, &scattered))
                        return attenuation * rayColor(camera, &scattered, depth - 1, world);
                    return @as(Vec4, @splat(0));
                },

                .metal => |metal| {
                    if (metal.scatter(r, &rec, &attenuation, &scattered))
                        return attenuation * rayColor(camera, &scattered, depth - 1, world);
                    return @as(Vec4, @splat(0));
                },

                .dielectric => |dielectric| {
                    if (dielectric.scatter(r, &rec, &attenuation, &scattered))
                        return rayColor(camera, &scattered, depth - 1, world);
                    return @as(Vec4, @splat(0));
                },
            }
        }

        //if we don't, return the direction the ray is pointing to * a fully white vector + the direction the ray is pointing at * blue ?
        // I'm guessing this is the "sky"
        // Idk why it can't just return blue in the first place?
        const unitDirection: Vec3 = unitVector(r.direction);
        const a = 0.5 * (unitDirection[1] + 1.0);
        return @as(Vec4, @splat(1.0 - a)) * @Vector(4, f32){ 1.0, 1.0, 1.0, 1.0 } + @as(Vec4, @splat(a)) * @Vector(4, f32){ 0.5, 0.7, 1.0, 1.0 };
    }

    pub fn render(camera: *Camera, world: std.ArrayList(Hittable), init: std.process.Init, renderer: *c.SDL_Renderer, frameBuffer: [][1080]Vec4, bufferToPass: [][1080][4]u8, texture: *c.SDL_Texture) !void {
        try initialize(camera);

        //main render loop
        var end: i64 = 0;
        var event: c.SDL_Event = undefined;

        outer: while (true) {
            //if (@atomicLoad(bool, &kill_switch, @import("std").builtin.AtomicOrder.unordered)) break;
            std.debug.print("Starting to render frame...\n", .{});
            const start = timeInMs(init);
            if (end != 0) {
                const deltaTime = start - end;

                if (@as(f32, @floatFromInt(deltaTime)) < (1000.0 / 60.0)) {
                    const sleepDuration = 1000.0 / 60.0 - @as(f32, @floatFromInt(deltaTime));
                    try std.Io.sleep(init.io, std.Io.Duration.fromMilliseconds(@intFromFloat(sleepDuration)), .real);
                }
            }

            _ = c.SDL_RenderClear(renderer);

            // for each pixel in our buffer and viewport width,
            // we shoot out a ray from the camera and call pixel color on it
            for (frameBuffer, 0..) |*row, y| {
                for (row, 0..) |_, x| {
                    var pixel_color: Vec4 = @as(Vec4, @splat(0));

                    for (0..@as(usize, camera.samples_per_pixel)) |_| {
                        _ = c.SDL_PollEvent(&event);
                        if (event.type == c.SDL_EVENT_QUIT) {
                            break :outer;
                        }
                        var r: Ray = camera.getRay(@as(f32, @floatFromInt(x)), @as(f32, @floatFromInt(y)));
                        pixel_color += camera.rayColor(&r, camera.max_depth, world);
                    }

                    row[x][0] = linearToGamma(pixel_color[0] * camera.pixel_samples_scale);
                    row[x][1] = linearToGamma(pixel_color[1] * camera.pixel_samples_scale);
                    row[x][2] = linearToGamma(pixel_color[2] * camera.pixel_samples_scale);
                    row[x][3] = linearToGamma(pixel_color[3] * camera.pixel_samples_scale);
                }
            }

            const converted = convertToU8(frameBuffer, bufferToPass);
            _ = c.SDL_UpdateTexture(texture, null, converted.ptr, 4 * image_width);
            _ = c.SDL_RenderTexture(renderer, texture, null, null);
            _ = c.SDL_RenderPresent(renderer);

            end = timeInMs(init);
            std.debug.print("Finished rendering frame in {d} seconds\n", .{@divTrunc(end - start, 1000)});
        }
    }

    pub fn initialize(camera: *Camera) !void {
        //camera.image_height = try std.math.divTrunc(i16, camera.image_width, camera.image_height);
        //camera.image_height = if (camera.image_height < 1) 1 else camera.image_height;
        //camera.center = @as(Vec3, @splat(0));
        camera.pixel_samples_scale = 1.0 / @as(f32, @floatFromInt(camera.samples_per_pixel));
        const focal_length = 1.0;
        const viewport_height = 2.0;
        const viewport_width = viewport_height * (@as(f32, @floatFromInt(image_width)) / @as(f32, @floatFromInt(image_height)));

        const viewport_u = @Vector(3, f32){ viewport_width, 0, 0 };
        const viewport_v = @Vector(3, f32){ 0, -viewport_height, 0 };

        camera.pixel_delta_u = viewport_u / @as(Vec3, @splat(image_width));
        camera.pixel_delta_v = viewport_v / @as(Vec3, @splat(image_height));

        const viewport_upper_left =
            camera.center - @Vector(3, f32){ 0, 0, focal_length } - viewport_u / @as(Vec3, @splat(2)) - viewport_v / @as(Vec3, @splat(2));
        camera.pixel00_loc = viewport_upper_left + @as(Vec3, @splat(0.5)) * (camera.pixel_delta_u + camera.pixel_delta_v);
    }

    pub fn getRay(camera: *Camera, i: f32, j: f32) Ray {
        const offset: Vec3 = sampleSquare();
        const pixel_sample = camera.pixel00_loc + (@as(Vec3, @splat(i + offset[0])) * camera.pixel_delta_u) + (@as(Vec3, @splat(j + offset[1])) * camera.pixel_delta_v);
        const ray_origin = camera.center;
        const ray_direction = pixel_sample - ray_origin;
        const ray: Ray = .{ .origin = ray_origin, .direction = ray_direction };
        return ray;
    }

    pub fn sampleSquare() Vec3 {
        return @Vector(3, f32){ std.Random.float(rand, f32) - 0.5, std.Random.float(rand, f32) + 0.5, 0 };
    }
};

const Interval = struct {
    min: f32 = infinity,
    max: f32 = -infinity,

    pub fn size(i: *Interval) f32 {
        return i.max - i.min;
    }

    pub fn contains(i: *const Interval, x: f32) bool {
        return i.min <= x and x <= i.max;
    }

    pub fn surrounds(i: *const Interval, x: f32) bool {
        return i.min < x and x < i.max;
    }
};

const HitRecord = struct {
    p: Vec3,
    normal: Vec3,
    material: Material,
    t: f32,
    frontFace: bool,

    pub fn setFaceNormal(h: *HitRecord, r: *const Ray, outwardNormal: Vec3) void {
        h.frontFace = dotProduct(r.direction, outwardNormal) < 0;
        h.normal = if (h.frontFace) outwardNormal else -outwardNormal;
    }
};

const Hittable = union(enum) { sphere: Sphere, triangle: Triangle };

const Material = union(enum) { lambertian: Lambertian, metal: Metal, dielectric: Dielectric };

const Lambertian = struct {
    albedo: Vec3,

    pub fn scatter(lambertian: *const Lambertian, hit_record: *const HitRecord, attenuation: *Vec4, scattered: *Ray) bool {
        var scatter_direction = hit_record.normal + randomUnitVector();

        if (nearZero(scatter_direction)) scatter_direction = hit_record.normal;

        scattered.origin = hit_record.p;
        scattered.direction = scatter_direction;
        attenuation[0] = lambertian.albedo[0];
        attenuation[1] = lambertian.albedo[1];
        attenuation[2] = lambertian.albedo[2];
        attenuation[3] = 1;
        return true;
    }
};

const Metal = struct {
    albedo: Vec3,
    fuzz: f32 = 1,

    pub fn scatter(metal: *const Metal, r_in: *const Ray, hit_record: *const HitRecord, attenuation: *Vec4, scattered: *Ray) bool {
        var reflected = reflect(r_in.direction, hit_record.normal);
        reflected = unitVector(reflected) + (@as(Vec3, @splat(metal.fuzz)) * randomUnitVector());
        scattered.origin = hit_record.p;
        scattered.direction = reflected;
        attenuation[0] = metal.albedo[0];
        attenuation[1] = metal.albedo[1];
        attenuation[2] = metal.albedo[2];
        attenuation[3] = 1;
        return dotProduct(scattered.direction, hit_record.normal) > 0;
    }
};

const Dielectric = struct {
    refraction_index: f32,

    pub fn scatter(dielectric: *const Dielectric, r_in: *const Ray, hit_record: *const HitRecord, attenuation: *Vec4, scattered: *Ray) bool {
        attenuation[1] = 1;
        attenuation[2] = 1;
        attenuation[3] = 1;
        const ri: f32 = if (hit_record.frontFace) (1.0 / dielectric.refraction_index) else dielectric.refraction_index;
        const unit_direction: Vec3 = unitVector(r_in.direction);

        const cos_theta: f32 = if (dotProduct(-unit_direction, hit_record.normal) < 1.0) (dotProduct(-unit_direction, hit_record.normal)) else 1.0;
        const sin_theta: f32 = std.math.sqrt(1.0 - cos_theta * cos_theta);
        const cannot_refract: bool = ri * sin_theta > 1.0;
        var direction: Vec3 = undefined;

        if (cannot_refract or reflectance(cos_theta, ri) > randomDouble())
            direction = reflect(unit_direction, hit_record.normal)
        else
            direction = refract(unit_direction, hit_record.normal, ri);

        scattered.origin = hit_record.p;
        scattered.direction = direction;
        return true;
    }
};

const Sphere = struct {
    center: Vec3,
    radius: f32,
    material: Material,

    pub fn hit(s: *const Sphere, r: *const Ray, ray_t: *Interval, hitRecord: *HitRecord) bool {
        const oc: Vec3 = s.center - r.origin;
        const t1 = dotProduct(r.direction, r.direction);
        const t2 = dotProduct(r.direction, oc);
        const t3 = lengthSquared(oc) - s.radius * s.radius;

        const discriminant = t2 * t2 - t1 * t3;
        if (discriminant < 0) return false;

        const sqrtd = std.math.sqrt(discriminant);

        var root = (t2 - sqrtd) / t1;

        // if the root is not within the interval,
        // AND if the root is not within the - interval
        // // we have, no solutions, it does not hit the sphere, return false
        if (!ray_t.surrounds(root)) {
            root = (t2 + sqrtd) / t1;
            if (!ray_t.surrounds(root)) return false;
        }

        hitRecord.t = root;
        hitRecord.p = r.at(hitRecord.t);
        const outwardNormal: Vec3 = (hitRecord.p - s.center) / @as(Vec3, @splat(s.radius));
        hitRecord.setFaceNormal(r, outwardNormal);
        hitRecord.material = s.material;
        //hitRecord.normal = (hitRecord.p - s.center) / @as(Vec3, @splat(s.radius));
        return true;
    }
};

// for each ray, we check against each object in our scene whether or not it intersects with it using the object's hit functions
// Which we are just checking math equations to see if they satisfy
// along the way we keep record of what was the closest object to the camera in closest so far
//
pub fn hit(r: *const Ray, ray_t: *Interval, rec: *HitRecord, world: std.ArrayList(Hittable)) bool {
    // var temp_rec: HitRecord = .{ .frontFace = false, .normal = @as(Vec3, @splat(0)), .p = @as(Vec3, @splat(0)), .t = 0.0 };
    var temp_rec: HitRecord = undefined;
    var hit_anything = false;
    var closest_so_far = ray_t.max;
    var interval: Interval = .{ .min = ray_t.min, .max = closest_so_far };

    for (world.items) |object| {
        switch (object) {
            .sphere => |sphere| {
                if (sphere.hit(r, &interval, &temp_rec)) {
                    hit_anything = true;
                    closest_so_far = temp_rec.t;
                    interval.max = closest_so_far;
                    rec.* = temp_rec;
                }
            },

            .triangle => {},
        }
    }
    return hit_anything;
}

const Triangle = struct {};
//const rand = std.Random.init();
// Utility functions
pub fn randomDouble() f32 {
    return std.Random.float(rand, f32); //I thought this would take random and a type?
}

pub fn randomDoubleInRange(min: f32, max: f32) f32 {
    return min + (max - min) * randomDouble();
}

pub fn vectorLength(v: Vec3) f32 {
    return std.math.sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2]);
}

pub fn dotProduct(v1: Vec3, v2: Vec3) f32 {
    return v1[0] * v2[0] + v1[1] * v2[1] + v1[2] * v2[2];
}

pub fn unitVector(v: Vec3) Vec3 {
    return v / @as(Vec3, @splat(vectorLength(v)));
}

pub fn lengthSquared(v: Vec3) f32 {
    return dotProduct(v, v);
}

pub fn degreesToRadians(degrees: f32) f32 {
    return degrees * pi / 180.0;
}

pub fn randomVector() Vec3 {
    return @Vector(3, f32){ randomDouble(), randomDouble(), randomDouble() };
}

pub fn randomVectorInRange(min: f32, max: f32) Vec3 {
    return @Vector(3, f32){ randomDoubleInRange(min, max), randomDoubleInRange(min, max), randomDoubleInRange(min, max) };
}

pub fn randomUnitVector() Vec3 {
    while (true) {
        const p = randomVectorInRange(0, 1);
        const lensq = lengthSquared(p);
        if (1e-160 < lensq and lensq <= 1) {
            return p / @as(Vec3, @splat(std.math.sqrt(lensq)));
        }
    }
}

pub fn randomVectorOnHemisphere(normal: Vec3) Vec3 {
    const vector = randomUnitVector();
    if (dotProduct(vector, normal) > 0.0) {
        return vector;
    } else {
        return -vector;
    }
}

pub fn linearToGamma(linear_component: f32) f32 {
    if (linear_component > 0) {
        return std.math.sqrt(linear_component);
    }
    return 0;
}

pub fn nearZero(v: Vec3) bool {
    const s = 1e-8;
    return std.math.approxEqAbs(f32, v[0], 0, s) and
        std.math.approxEqAbs(f32, v[1], 0, s) and
        std.math.approxEqAbs(f32, v[2], 0, s);
}

pub fn reflect(v: Vec3, n: Vec3) Vec3 {
    return v - @as(Vec3, @splat(2)) * @as(Vec3, @splat(dotProduct(v, n))) * n;
}

pub fn refract(v: Vec3, n: Vec3, etai_over_etat: f32) Vec3 {
    const cos_theta: f32 = if (dotProduct(-v, n) < 1) dotProduct(-v, n) else 1;
    const r_out_perp: Vec3 = @as(Vec3, @splat(etai_over_etat)) * (v + @as(Vec3, @splat(cos_theta)) * n);
    const r_out_parallel = @as(Vec3, @splat(-std.math.sqrt(@abs(1.0 - dotProduct(r_out_perp, r_out_perp))))) * n;
    return r_out_perp + r_out_parallel;
}

pub fn reflectance(cosine: f32, refraction_index: f32) f32 {
    var r0: f32 = (1 - refraction_index) / (1 + refraction_index);
    r0 = r0 * r0;
    return r0 + (1 - r0) * std.math.pow(f32, (1 - cosine), 5);
}

pub fn main(init: std.process.Init) !void {

    //if SDL failed to initialize return early
    if (!c.SDL_Init(c.SDL_INIT_VIDEO)) {
        std.debug.print("SDL_Init failed: {s}\n", .{c.SDL_GetError()});
        return error.SDLInitFailed;
    }

    // Resolution and framebuffer based on that, initialized to 0
    const resolutionH: i32 = 720;
    const resolutionW: i32 = 1080;

    // Initialize random
    const ioSrc = std.Random.IoSource{ .io = init.io };
    rand = std.Random.IoSource.interface(&ioSrc);

    const allocator = std.heap.page_allocator;

    const frameBuffer = try allocator.alloc([resolutionW]Vec4, resolutionH);
    defer allocator.free(frameBuffer);

    const bufferToPass = try allocator.alloc([resolutionW][4]u8, resolutionH);
    defer allocator.free(bufferToPass);

    // zero it out
    for (frameBuffer) |*row| {
        row.* = @splat(@splat(0));
    }

    var world: std.ArrayList(Hittable) = .empty;
    defer world.deinit(allocator);

    const material_ground: Material = .{ .lambertian = .{ .albedo = @Vector(3, f32){ 0.8, 0.8, 0 } } };
    const material_center: Material = .{ .lambertian = .{ .albedo = @Vector(3, f32){ 0.1, 0.2, 0.5 } } };
    const material_left: Material = .{ .dielectric = .{ .refraction_index = 1.5 } };
    const material_bubble: Material = .{ .dielectric = .{ .refraction_index = 1.0 / 1.5 } };
    const material_right: Material = .{ .metal = .{ .albedo = @Vector(3, f32){ 0.8, 0.6, 0.2 }, .fuzz = 0.3 } };

    const sphere1: Hittable = .{ .sphere = .{ .center = @Vector(3, f32){ 0, -100.5, -1 }, .radius = 100, .material = material_ground } };
    const sphere2: Hittable = .{ .sphere = .{ .center = @Vector(3, f32){ 0, 0, -1.2 }, .radius = 0.5, .material = material_center } };
    const sphere3: Hittable = .{ .sphere = .{ .center = @Vector(3, f32){ -1.0, 0, -1 }, .radius = 0.5, .material = material_left } };
    const sphere3_bubble: Hittable = .{ .sphere = .{ .center = @Vector(3, f32){ -1.0, 0, -1 }, .radius = 0.4, .material = material_bubble } };
    const sphere4: Hittable = .{ .sphere = .{ .center = @Vector(3, f32){ 1.0, 0, -1 }, .radius = 0.5, .material = material_right } };
    try world.append(allocator, sphere1);
    try world.append(allocator, sphere2);
    try world.append(allocator, sphere3);
    try world.append(allocator, sphere3_bubble);
    try world.append(allocator, sphere4);

    const window: *c.SDL_Window = c.SDL_CreateWindow("Raytracer", resolutionW, resolutionH, 0) orelse {
        std.debug.print("SDL_CreateWindow failed: {s}\n", .{c.SDL_GetError()});
        return error.SDLWindowFailed;
    };

    const renderer: *c.SDL_Renderer = c.SDL_CreateRenderer(window, null) orelse {
        return error.anyerror;
    };

    const texture: *c.SDL_Texture = c.SDL_CreateTexture(renderer, c.SDL_PIXELFORMAT_RGBA32, c.SDL_TEXTUREACCESS_STREAMING, resolutionW, resolutionH) orelse {
        return error.anyerror;
    };

    var cam: Camera = .{ .aspect_ratio = 16.0 / 9.0, .center = @as(Vec3, @splat(0)), .pixel00_loc = @as(Vec3, @splat(0)), .pixel_delta_u = @as(Vec3, @splat(0)), .pixel_delta_v = @as(Vec3, @splat(0)), .pixel_samples_scale = 0 };

    //const config: std.Thread.SpawnConfig = .{ .stack_size = stack_size };
    //const pollingThread = try std.Thread.spawn(config, pollForEndProgram, .{});

    try cam.render(world, init, renderer, frameBuffer, bufferToPass, texture);
    //pollingThread.join();

    c.SDL_DestroyRenderer(renderer);
    c.SDL_DestroyTexture(texture);
    c.SDL_DestroyWindow(window);
    c.SDL_Quit();
}

pub fn pollForEndProgram() void {
    var event: c.SDL_Event = undefined;
    while (true) {
        _ = c.SDL_PollEvent(&event);
        if (event.type == c.SDL_EVENT_QUIT) {
            @atomicStore(bool, &kill_switch, true, @import("std").builtin.AtomicOrder.unordered);
            break;
        }
    }
}

pub fn remap(v: f32, x: f32, y: f32, a: f32, b: f32) f32 {
    return (a + ((v - x) / (y - x)) * (b - a));
}

pub fn timeInMs(init: std.process.Init) i64 {
    return std.Io.Timestamp.toMilliseconds(std.Io.Timestamp.now(init.io, .real));
}

// Get the f32 formatted buffer and convert it to what SDL3 expects, which is instead of Vec4(f32, f32, f32, f32)
// [u8, u8, u8, u8]
pub fn convertToU8(floatBuffer: [][1080]Vec4, intBuffer: [][1080][4]u8) [][1080][4]u8 {
    for (floatBuffer, 0..) |row, y| {
        for (row, 0..) |_, x| {
            intBuffer[y][x][0] = @as(u8, @intFromFloat(remap(std.math.clamp(floatBuffer[y][x][0], 0, 1), 0, 1, 0, 255)));
            intBuffer[y][x][1] = @as(u8, @intFromFloat(remap(std.math.clamp(floatBuffer[y][x][1], 0, 1), 0, 1, 0, 255)));
            intBuffer[y][x][2] = @as(u8, @intFromFloat(remap(std.math.clamp(floatBuffer[y][x][2], 0, 1), 0, 1, 0, 255)));
            intBuffer[y][x][3] = @as(u8, @intFromFloat(remap(std.math.clamp(floatBuffer[y][x][3], 0, 1), 0, 1, 0, 255)));
        }
    }
    return intBuffer;
}
