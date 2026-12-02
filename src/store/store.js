// 极简发布订阅 Store：createStore({ state, reducers, middleware })
export function createStore({ state, reducers = {}, middleware = [] }) {
  let currentState = state;
  const listeners = new Set();

  const store = {
    getState: () => currentState,
    dispatch: (action) => {
      const reducer = reducers[action.type];
      if (reducer) {
        const next = reducer(currentState, action.payload);
        if (next !== undefined) currentState = next;
      }
      middleware.forEach((m) => m(store)(action));
      listeners.forEach((fn) => fn(currentState));
    },
    subscribe: (fn) => {
      listeners.add(fn);
      return () => listeners.delete(fn);
    },
    select: (sel) => sel(currentState)
  };
  return store;
}