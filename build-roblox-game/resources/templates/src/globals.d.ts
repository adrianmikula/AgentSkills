declare global {
    interface KnitServices {
        ExampleService: import("server/example-service").ExampleServiceType;
    }

    interface KnitControllers {
        ExampleController: typeof import("client/example-controller").ExampleController;
    }
}

declare global {
    function describe(name: string, callback: () => void): void;
    function test(name: string, callback: () => void): void;
    function it(name: string, callback: () => void): void;
    function beforeEach(callback: () => void): void;
    function afterEach(callback: () => void): void;
    function expect(value: unknown): {
        to: {
            equal(expected: unknown): void;
        };
        toBe(expected: unknown): void;
        toBeUndefined(): void;
        toBeDefined(): void;
    };
}

export { };
